using System.Collections.Concurrent;
using System.Globalization;
using System.Reflection;
using System.Text.RegularExpressions;

namespace WowAiBridge;

// Cevapları Windows'un konuşma sesleriyle sesli okur (SAPI 5, COM geç bağlama).
// SAPI5 seslerinin yanında OneCore sesleri de listelenir: Türkçe "Microsoft Tolga"
// çoğu makinede yalnız OneCore'da vardır. Görünmez gönderim için kurulan sessiz
// "ClaudeChat" sesi listeye hiç girmez, yani asla okumak için kullanılmaz.
// Bütün COM işleri tek bir STA arka plan iş parçacığında, sırayla yapılır.
static class Speech
{
    public record Voice(string Id, string Description, string Language, bool OneCore)
    {
        public bool Turkish => new[] { "Turkish", "Türkçe", "tr-TR", "Tolga" }.Any(k =>
            (Description ?? "").Contains(k, StringComparison.OrdinalIgnoreCase) ||
            (Language ?? "").Contains(k, StringComparison.OrdinalIgnoreCase));

        public bool English => (Language ?? "").StartsWith("en", StringComparison.OrdinalIgnoreCase) ||
            new[] { "English", "İngilizce" }.Any(k => (Description ?? "").Contains(k, StringComparison.OrdinalIgnoreCase));
    }

    // "Dene" düğmesinin cümlesi, arayüz dilinde.
    public static string Sample => Locale.T("Merhaba, ben Claude. Oyundaki cevaplarını bu sesle okuyacağım.",
        "Hi, I'm Claude. I'll read your in-game answers in this voice.");

    const int SVSFlagsAsync = 1, SVSFPurgeBeforeSpeak = 2, SVSFIsNotXML = 16;
    const int SSFMCreateForWrite = 3, SAFT22kHz16BitMono = 22;
    const string Sapi5Voices = @"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Speech\Voices";
    const string OneCoreVoices = @"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Speech_OneCore\Voices";
    const string TransportVoice = "ClaudeChat";

    static readonly BlockingCollection<Action> work = new();
    static readonly object startGate = new();
    static Thread thread;

    // Bunlar yalnız okuyucu iş parçacığında kullanılır.
    static dynamic voice;
    static string voiceId;
    static List<(Voice Info, object Token)> tokens;

    // ---- Dışarıya açık --------------------------------------------------------

    // Okumaya uygun sesler (SAPI5 önce, sonra OneCore). Her çağrıda yeniden okunur.
    public static Task<IReadOnlyList<Voice>> VoicesAsync() => Run<IReadOnlyList<Voice>>(() =>
    {
        tokens = null;
        return Tokens().Select(t => t.Info).ToList();
    });

    public static IReadOnlyList<Voice> Voices() => VoicesAsync().GetAwaiter().GetResult();

    // Okumayı başlatır ve hemen döner. Önceki okuma varsa önce susturulur.
    // lang: metnin dili ("tr"/"en", boşsa Türkçe); ses otomatikse buna uyan ses seçilir.
    public static void Speak(string text, AppSettings cfg, Action<string> onError = null, string lang = null)
    {
        string clean = Clean(text);
        if (clean == "")
        {
            Stop();
            return;
        }
        string wanted = cfg?.SpeechVoice ?? "";
        int rate = Math.Clamp(cfg?.SpeechRate ?? 0, -10, 10);
        Post(() =>
        {
            try
            {
                voice ??= Create("SAPI.SpVoice");
                voice.Speak("", SVSFlagsAsync | SVSFPurgeBeforeSpeak);
                var (info, token) = Choose(wanted, lang);
                if (info.Id != voiceId)
                {
                    SetRef(voice, "Voice", token);
                    voiceId = info.Id;
                }
                voice.Rate = rate;
                voice.Speak(clean, SVSFlagsAsync | SVSFPurgeBeforeSpeak | SVSFIsNotXML);
            }
            catch (Exception e)
            {
                onError?.Invoke(e.Message);
            }
        });
    }

    public static void Stop() => Post(() =>
    {
        try { voice?.Speak("", SVSFlagsAsync | SVSFPurgeBeforeSpeak); } catch { }
    });

    // Sınama için: metni hoparlöre değil bir WAV dosyasına okur, seçilen sesi döndürür.
    public static Voice RenderToWav(string text, AppSettings cfg, string path, string lang = null)
    {
        string clean = Clean(text);
        string wanted = cfg?.SpeechVoice ?? "";
        int rate = Math.Clamp(cfg?.SpeechRate ?? 0, -10, 10);
        string file = Path.GetFullPath(path);
        return Run(() =>
        {
            dynamic v = Create("SAPI.SpVoice");
            var (info, token) = Choose(wanted, lang);
            SetRef(v, "Voice", token);
            v.Rate = rate;
            dynamic format = Create("SAPI.SpAudioFormat");
            format.Type = SAFT22kHz16BitMono;
            dynamic stream = Create("SAPI.SpFileStream");
            SetRef(stream, "Format", format);
            stream.Open(file, SSFMCreateForWrite, false);
            try
            {
                // Çıkış önce dosyaya bağlanır, okuma ondan sonra: hoparlörden ses çıkmaz.
                SetRef(v, "AudioOutputStream", stream);
                v.Speak(clean, SVSFIsNotXML); // eşzamanlı: dosya bitince döner
            }
            finally
            {
                stream.Close();
            }
            return info;
        }).GetAwaiter().GetResult();
    }

    // Oyun metnini okunur hale getirir: WoW kaçışları ve renk kodları gider, boşluklar toplanır.
    public static string Clean(string text)
    {
        string t = (text ?? "").Replace("\r", "").Replace("||", " ");
        t = Regex.Replace(t, @"\|c[0-9A-Fa-f]{8}", "");
        t = t.Replace("|r", "");
        t = Regex.Replace(t, @"\|H[^|]*\|h", ""); // bağlantının görünmeyen kısmı; görünen ad kalır
        t = t.Replace("|h", "");
        t = Regex.Replace(t, @"\|T[^|]*\|t", ""); // simge
        t = Regex.Replace(t, @"(?m)^[ \t]*[-•][ \t]+", ""); // liste imleri "eksi" diye okunmasın
        t = Regex.Replace(t, @"(?<=[^\s.!?:;,])[ \t]*\n\s*", ". "); // satır sonları cümle arası olsun
        t = Regex.Replace(t, @"\s+", " ").Trim();
        return t;
    }

    // ---- Okuma iş parçacığı ---------------------------------------------------

    static void Post(Action action)
    {
        lock (startGate)
        {
            if (thread == null)
            {
                thread = new Thread(Loop) { IsBackground = true, Name = "Speech" };
                thread.SetApartmentState(ApartmentState.STA);
                thread.Start();
            }
        }
        work.Add(action);
    }

    static void Loop()
    {
        foreach (var action in work.GetConsumingEnumerable())
        {
            try { action(); } catch { /* her iş kendi hatasını bildirir */ }
        }
    }

    static Task<T> Run<T>(Func<T> f)
    {
        var tcs = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        Post(() =>
        {
            try { tcs.SetResult(f()); }
            catch (Exception e) { tcs.SetException(e); }
        });
        return tcs.Task;
    }

    // ---- Sesler ---------------------------------------------------------------

    // İstenen ses; yoksa metnin dilinde (İngilizce metne İngilizce ses) görünen ilk ses;
    // o da yoksa eskisi gibi Türkçe görünen ilk ses; o da yoksa ilk ses.
    static (Voice Info, object Token) Choose(string wanted, string lang)
    {
        var list = Tokens();
        if (list.Count == 0) throw new InvalidOperationException(Locale.T("Windows'ta okumaya uygun bir konuşma sesi yok.", "Windows has no speech voice suitable for reading."));
        int i = -1;
        if (!string.IsNullOrEmpty(wanted))
            i = list.FindIndex(t => t.Info.Id.Equals(wanted, StringComparison.OrdinalIgnoreCase) || t.Info.Description == wanted);
        if (i < 0 && Locale.IsEn(lang)) i = list.FindIndex(t => t.Info.English);
        if (i < 0) i = list.FindIndex(t => t.Info.Turkish);
        return list[Math.Max(i, 0)];
    }

    static List<(Voice Info, object Token)> Tokens()
    {
        if (tokens != null) return tokens;
        var list = new List<(Voice Info, object Token)>();
        foreach (var (category, oneCore) in new[] { (Sapi5Voices, false), (OneCoreVoices, true) })
        {
            dynamic all;
            try
            {
                dynamic cat = Create("SAPI.SpObjectTokenCategory");
                cat.SetId(category, false);
                all = cat.EnumerateTokens("", "");
            }
            catch { continue; } // bu Windows'ta OneCore sesleri yok
            int count = all.Count;
            for (int n = 0; n < count; n++)
            {
                dynamic token = all.Item(n);
                string id = Try(() => (string)token.Id) ?? "";
                string name = Try(() => (string)token.GetAttribute("Name")) ?? "";
                string desc = Try(() => (string)token.GetDescription(0)) ?? "";
                if (name.StartsWith(TransportVoice, StringComparison.OrdinalIgnoreCase) ||
                    desc.StartsWith(TransportVoice, StringComparison.OrdinalIgnoreCase)) continue; // sessiz gönderim sesi
                if (desc == "") desc = name != "" ? name : id;
                if (id == "" || list.Any(t => t.Info.Id.Equals(id, StringComparison.OrdinalIgnoreCase) ||
                                              t.Info.Description.Equals(desc, StringComparison.OrdinalIgnoreCase))) continue;
                string lang = Language(Try(() => (string)token.GetAttribute("Language")));
                list.Add((new Voice(id, desc, lang, oneCore), (object)token));
            }
        }
        return tokens = list;
    }

    // SAPI dil özniteliği onaltılık LCID'dir ("41F;409" gibi): ilkini "tr-TR" biçimine çevirir.
    static string Language(string attr)
    {
        string first = (attr ?? "").Split(';')[0].Trim();
        try { return CultureInfo.GetCultureInfo(int.Parse(first, NumberStyles.HexNumber)).Name; }
        catch { return first; }
    }

    static T Try<T>(Func<T> f)
    {
        try { return f(); } catch { return default; }
    }

    static dynamic Create(string progId) => Activator.CreateInstance(Type.GetTypeFromProgID(progId, true));

    // COM nesnesi atanan özellikler (VBScript'teki "Set"): açıkça PROPERTYPUTREF ile.
    static void SetRef(object target, string name, object value) =>
        target.GetType().InvokeMember(name, BindingFlags.PutRefDispProperty, null, target, new[] { value });
}
