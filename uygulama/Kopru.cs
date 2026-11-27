using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using System.Threading.Channels;

namespace ClaudeWowKoprusu;

// Köprünün çekirdeği: oyundan gelen soruları toplar (görünmez ses ya da pano),
// Claude'a sorar, cevabı posta kutularına yazar ve zili çalar. Ayrıca oyunun
// "uygulama açık mı" sorusu için nabız dosyalarını günceller.
// Oyun tarafı: ClaudeChat\Kopru.lua.
class Kopru : IDisposable
{
    public class Request
    {
        [JsonPropertyName("id")] public string Id { get; set; }
        [JsonPropertyName("q")] public string Question { get; set; }
        [JsonPropertyName("h")] public List<Turn> History { get; set; }
        [JsonPropertyName("ctx")] public string Context { get; set; }
        [JsonPropertyName("sig")] public int Signal { get; set; }
        [JsonPropertyName("reset")] public bool Reset { get; set; }
        [JsonPropertyName("addon")] public string AddonVersion { get; set; }
        // Sohbet hafızası (addon 0.4+): c = oyundaki sohbetin anahtarı, m = o sohbette hafıza açık mı.
        [JsonPropertyName("c")] public string Chat { get; set; }
        [JsonPropertyName("m")] public bool Memory { get; set; }
        // Ekran görüntüsü (addon 0.5+): görüntünün alındığı an, unix saniye (yoksa 0).
        [JsonPropertyName("shot")] public long Shot { get; set; }
        // Uygulamanın doldurduğu: "var" = resim soruya eklendi, "yok" = istendi ama bulunamadı.
        [JsonIgnore] public string ShotState { get; set; }
        // Oyuncunun seçtiği dil: "tr" ya da "en". Cevap bu dilde istenir; uygulamanın oyuna
        // yazdığı hata metinleri de. Boşsa Türkçe (eski addon sürümleri göndermez).
        [JsonPropertyName("lang")] public string Lang { get; set; }
        // Yan istek türü (sohbete yazılmaz): "tr" = gelen mesajı oyuncunun diline (Lang),
        // "tren" = oyuncunun yazdığını İngilizce sohbete çevir.
        [JsonPropertyName("kind")] public string Kind { get; set; }
        [JsonPropertyName("from")] public string From { get; set; }        // çevrilecek mesajı yazan
        [JsonPropertyName("g")] public bool Guide { get; set; }            // rehber modu: @adim satırları istenir
        [JsonPropertyName("cn")] public string ChatName { get; set; }      // oyundaki sohbetin adı (oturum listesi için)
        [JsonPropertyName("death")] public string Death { get; set; }      // son ölümün kaydı ("neden öldüm?")
        // Komut (Claude'a sorulmaz): "oku" = Text'i sesli oku, "sus" = okumayı durdur.
        [JsonPropertyName("cmd")] public string Command { get; set; }
        [JsonPropertyName("t")] public string Text { get; set; }
        [JsonIgnore] public string Source { get; set; }
    }

    public class Turn
    {
        [JsonPropertyName("r")] public string Role { get; set; }
        [JsonPropertyName("t")] public string Text { get; set; }
    }

    public class StoredAnswer
    {
        public string Id { get; set; }
        public bool Ok { get; set; }
        public string Text { get; set; }
        public string Model { get; set; }
        public int Seconds { get; set; }
        public List<MapPoint> Points { get; set; } // cevabın gösterdiği yerler (yoksa null)
        public List<Step> Steps { get; set; }      // rehber adımları (yoksa null)
        public List<Reminder> Reminders { get; set; } // hatırlatmalar (yoksa null)
        public List<Macro> Macros { get; set; }    // tek tıkla oluşturulacak makrolar (yoksa null)
        public List<BarSlot> Bar { get; set; }     // eylem çubuğuna dizilecek yetenekler (yoksa null)
    }

    // Eylem çubuğu yuvası: ana çubuktaki tuş (1-12) ve oraya konacak büyü, eşya ya da
    // makronun oyundaki adı (değiştirilmeden oyuna gider).
    public class BarSlot
    {
        public int Slot { get; set; }
        public string Name { get; set; }
    }

    // Makro: oyundaki adı (en fazla 16 harf) ve satırları (değiştirilmeden oyuna gider).
    public class Macro
    {
        public string Name { get; set; }
        public string Body { get; set; }
    }

    // Rehber adımı: kısa metin, isteğe bağlı yer ve ilgili görev.
    public class Step
    {
        public string Text { get; set; }
        public string Map { get; set; }
        public double? X { get; set; }
        public double? Y { get; set; }
        public string Quest { get; set; }
    }

    // Hatırlatma: When = level | zone | time, Value = seviye / bölge adı / dakika.
    public class Reminder
    {
        public string When { get; set; }
        public string Value { get; set; }
        public string Text { get; set; }
    }

    // Haritada düğme olacak bir yer: bölge adı, 0-100 koordinat, kısa etiket.
    public class MapPoint
    {
        public string Map { get; set; }
        public double X { get; set; }
        public double Y { get; set; }
        public string Label { get; set; }
    }

    public record Activity(DateTime At, string Question, string Answer, bool Ok, string Model, double Seconds, string Source);

    const int KeepAnswers = 10;
    static readonly Regex Message = new(@"CLCH:([^:\s]+):(\d+)/(\d+):([A-Za-z0-9+/=\s]*)", RegexOptions.CultureInvariant);

    readonly Func<Ayarlar> config;
    readonly Action<string> log;
    readonly Channel<Request> queue = Channel.CreateUnbounded<Request>();
    readonly Dictionary<string, (string[] Parts, DateTime At)> partial = new();
    readonly HashSet<string> seen = new();
    readonly object gate = new();
    List<StoredAnswer> answers;
    System.Threading.Timer inboxTimer, beatTimer;
    int beat = 1;
    bool polling;

    public event Action<Activity> Answered;
    public event Action<Request> Received;
    public string Reason { get; set; } // null | "need-login" | "problem"
    public DateTime? LastRequestAt { get; private set; }
    public bool Busy { get; private set; }

    public Kopru(Func<Ayarlar> config, Action<string> log)
    {
        this.config = config;
        this.log = log;
        answers = LoadAnswers();
    }

    public void Start()
    {
        Directory.CreateDirectory(Yollar.TtsInbox);
        inboxTimer = new System.Threading.Timer(_ => PollVoiceInbox(), null, 0, 150);
        beatTimer = new System.Threading.Timer(_ => Beat(), null, 0, 3000);
        _ = Task.Run(Worker);
    }

    // ---- Gelen sorular ------------------------------------------------------

    void PollVoiceInbox()
    {
        if (polling) return;
        polling = true;
        try
        {
            Directory.CreateDirectory(Yollar.TtsInbox);
            foreach (var file in Directory.GetFiles(Yollar.TtsInbox, "*.txt").OrderBy(f => f, StringComparer.Ordinal))
            {
                string text;
                try { text = File.ReadAllText(file, Encoding.UTF8); } catch { continue; }
                try { File.Delete(file); } catch { }
                Feed(text, "ses");
            }
        }
        catch (Exception e)
        {
            log(Dil.T("Ses gelen kutusu okunamadı: ", "Could not read the voice inbox: ") + e.Message);
        }
        finally
        {
            polling = false;
        }
    }

    // Bir "CLCH:" mesajı (sesten ya da panodan). Soru tamamlanınca kuyruğa girer.
    public bool Feed(string text, string source)
    {
        var m = Message.Match(text ?? "");
        if (!m.Success) return false;
        string id = m.Groups[1].Value;
        int part = int.Parse(m.Groups[2].Value), total = int.Parse(m.Groups[3].Value);
        if (part < 1 || total < 1 || part > total || total > 1000) return false;
        string data = Regex.Replace(m.Groups[4].Value, @"\s+", "");
        string[] parts;
        lock (gate)
        {
            if (seen.Contains(id)) return true; // aynı soru ikinci kez geldi (ör. hem ses hem pano)
            foreach (var old in partial.Where(p => DateTime.UtcNow - p.Value.At > TimeSpan.FromMinutes(1)).Select(p => p.Key).ToList())
                partial.Remove(old);
            // Parça sayısı farklıysa (yarım kalan sesli gönderimin ardından tek parça pano) baştan başla.
            if (!partial.TryGetValue(id, out var entry) || entry.Parts.Length != total)
            {
                entry = (new string[total], DateTime.UtcNow);
                partial[id] = entry;
            }
            entry.Parts[part - 1] = data;
            if (entry.Parts.Any(p => p == null)) return true;
            partial.Remove(id);
            seen.Add(id);
            parts = entry.Parts;
        }
        try
        {
            var req = Decode(parts);
            req.Source = source;
            if (string.IsNullOrWhiteSpace(req.Id)) req.Id = id;
            if (!string.IsNullOrEmpty(req.Command))
            {
                RunCommand(req);
                return true;
            }
            queue.Writer.TryWrite(req);
        }
        catch (Exception e)
        {
            log(Dil.T("Bozuk soru mesajı atlandı: ", "Skipped a broken question message: ") + e.Message);
        }
        return true;
    }

    // Oyundan gelen komutlar: Claude'a sorulmaz, kuyruğa girmez, zil çalmaz.
    void RunCommand(Request req)
    {
        switch (req.Command)
        {
            case "oku": // ses, metnin diline (Lang) göre seçilir
                string text = Okuyucu.Clean(req.Text);
                Okuyucu.Speak(text, config(), e => log(Dil.T("Sesli okunamadı: ", "Could not read aloud: ") + e), req.Lang);
                log(text == "" ? Dil.T("Sesli okuma: okunacak metin boş.", "Reading aloud: the text is empty.")
                    : Dil.T($"Sesli okunuyor ({text.Length} karakter).", $"Reading aloud ({text.Length} characters)."));
                break;
            case "sus":
                Okuyucu.Stop();
                log(Dil.T("Sesli okuma durduruldu.", "Reading aloud stopped."));
                break;
            case "iptal": // t = iptal edilen sorunun kimliği
                CancelRequest(req.Text);
                break;
            case "ac": // t = sohbet anahtarı
                OpenOnPc(req.Text);
                break;
            case "rapor": // t = /claude test sonucu ya da tek satırlık ek (bağlantıya tıklandı)
                SaveGameTest(req.Text);
                break;
            default:
                log(Dil.T("Bilinmeyen komut atlandı: ", "Skipped an unknown command: ") + req.Command);
                break;
        }
    }

    static Request Decode(string[] parts)
    {
        string joined = string.Concat(parts);
        byte[] bytes;
        try
        {
            bytes = Convert.FromBase64String(joined);
        }
        catch (FormatException)
        {
            // Oyunun "End" yer imi son parçaya yapışmış olabilir.
            bytes = Convert.FromBase64String(Regex.Replace(joined, "End$", ""));
        }
        return JsonSerializer.Deserialize<Request>(Encoding.UTF8.GetString(bytes))
            ?? throw new InvalidDataException(Dil.T("boş istek", "empty request"));
    }

    // ---- Cevaplama ----------------------------------------------------------

    async Task Worker()
    {
        await foreach (var req in queue.Reader.ReadAllAsync())
        {
            Busy = true;
            LastRequestAt = DateTime.Now;
            Received?.Invoke(req);
            var cfg = config();
            StoredAnswer stored;
            ClaudeIstemci.Answer answer = null;
            string spoken = null;
            using var cancel = new CancellationTokenSource();
            lock (gate)
            {
                current = (req.Id, cancel);
                if (canceled.Remove(req.Id)) cancel.Cancel(); // sırada beklerken iptal edildi
            }
            try
            {
                if (req.Reset) ResetSignals(cfg.WowDir);
                cancel.Token.ThrowIfCancellationRequested();
                string image = await PrepareShot(cfg, req, log);
                try
                {
                    answer = await AskClaude(cfg, req, log, image, SetProgress, cancel.Token);
                }
                finally
                {
                    if (image != null) try { File.Delete(image); } catch { }
                }
                var points = ExtractPoints(answer.Text, out string clean);
                var steps = ExtractSteps(clean, out clean);
                var reminders = ExtractReminders(clean, out clean);
                var macros = ExtractMacros(clean, out clean);
                var bar = ExtractBar(clean, out clean);
                stored = new StoredAnswer
                {
                    Id = req.Id, Ok = true, Text = Format(clean, cfg.Ascii),
                    Model = answer.Model, Seconds = (int)Math.Round(answer.Seconds),
                    Points = points.Count > 0 ? points : null,
                    Steps = steps.Count > 0 ? steps : null,
                    Reminders = reminders.Count > 0 ? reminders : null,
                    Macros = macros.Count > 0 ? macros : null,
                    Bar = bar.Count > 0 ? bar : null,
                };
                spoken = string.IsNullOrEmpty(req.Kind) ? Format(clean, false) : null; // çeviri sesli okunmaz
            }
            catch (OperationCanceledException) when (cancel.IsCancellationRequested)
            {
                // Oyun bu cevabı göstermez; zil yine çalar ki sıradaki cevaplar kaymasın.
                stored = new StoredAnswer { Id = req.Id, Ok = false, Text = Dil.T(req.Lang, "İptal edildi.", "Canceled.") };
                log(Dil.T("Soru oyundan iptal edildi.", "The question was canceled in the game."));
            }
            catch (Exception e)
            {
                // Hata metni oyunda görünür: AskClaude ve ClaudeIstemci onu isteğin dilinde yazar.
                stored = new StoredAnswer { Id = req.Id, Ok = false, Text = Format(e.Message, cfg.Ascii) };
            }
            finally
            {
                lock (gate) current = (null, null);
                SetProgress(null);
            }
            try
            {
                lock (gate)
                {
                    answers.Add(stored);
                    if (answers.Count > KeepAnswers) answers.RemoveRange(0, answers.Count - KeepAnswers);
                    SaveAnswers();
                }
                Publish(cfg);
                Ring(cfg.WowDir, req.Signal);
                if (stored.Ok && cfg.ReadAloud && spoken != null)
                    Okuyucu.Speak(spoken, cfg, e => log(Dil.T("Sesli okunamadı: ", "Could not read aloud: ") + e), req.Lang);
            }
            catch (Exception e)
            {
                log(Dil.T("Cevap oyuna yazılamadı: ", "Could not write the answer to the game: ") + e.Message);
            }
            Busy = false;
            var activity = new Activity(DateTime.Now, req.Question, stored.Text, stored.Ok, stored.Model, answer?.Seconds ?? 0, req.Source);
            try { Gecmis.Append(activity); }
            catch (Exception e) { log(Dil.T("Soru geçmişine yazılamadı: ", "Could not write to the question history: ") + e.Message); }
            Answered?.Invoke(activity);
        }
    }

    // ---- İptal ve ilerleme ----------------------------------------------------

    (string Id, CancellationTokenSource Cancel) current;
    readonly HashSet<string> canceled = new();
    string progress;

    void CancelRequest(string id)
    {
        if (string.IsNullOrWhiteSpace(id)) return;
        lock (gate)
        {
            if (current.Id == id) current.Cancel?.Cancel();
            else
            {
                if (canceled.Count > 100) canceled.Clear();
                canceled.Add(id); // sırada: sırası gelince Claude'a sorulmadan geçilir
            }
        }
    }

    // Oyuna "Claude web'de arıyor" bilgisi: sig\web.wav çalarsa addon bunu yazar.
    void SetProgress(string state)
    {
        bool web = state == "web";
        if ((progress == "web") == web) { progress = state; return; }
        progress = state;
        try
        {
            string wow = config().WowDir;
            string file = Yollar.StatusFile(wow, "web");
            if (Yollar.IsWowDir(wow) && File.Exists(file))
                Dosya.WriteAtomic(file, web ? Dosya.SilentWav() : Dosya.Empty);
        }
        catch { /* oyun klasörü o an erişilemez */ }
    }

    // Oyundaki /claude test: sonuç %APPDATA%\ClaudeChat\oyun-sinama.txt dosyasına eklenir,
    // sorunlar günlüğe yazılır. Dosya büyürse yalnız son kısmı kalır.
    public void SaveGameTest(string text)
    {
        text = (text ?? "").Replace("\r", "").Trim();
        if (text == "") return;
        var lines = text.Split('\n');
        try
        {
            Directory.CreateDirectory(Yollar.DataDir);
            string file = Yollar.GameTestFile;
            string old = File.Exists(file) ? File.ReadAllText(file, Encoding.UTF8) : "";
            if (old.Length > 60000) old = old[^40000..];
            Dosya.WriteAtomic(file, old + $"=== {DateTime.Now:dd.MM.yyyy HH:mm:ss} ===\n{text}\n\n");
        }
        catch (Exception e)
        {
            log(Dil.T("Oyun sınaması kaydedilemedi: ", "Could not save the game test: ") + e.Message);
        }
        if (lines.Length == 1)
        {
            log(Dil.T("Oyun sınaması: ", "Game test: ") + lines[0]);
            return;
        }
        // Addon İngilizce arayüzde "[problem]" de yazabilir.
        var problems = lines.Select(l => l.StartsWith("[sorun]") ? l["[sorun]".Length..] : l.StartsWith("[problem]") ? l["[problem]".Length..] : null)
            .Where(l => l != null).Select(l => l.Trim()).ToList();
        log(problems.Count == 0
            ? Dil.T($"Oyun sınaması geldi: {lines.Length} madde, sorun yok (oyun-sinama.txt).", $"Game test received: {lines.Length} items, no problems (oyun-sinama.txt).")
            : Dil.T($"Oyun sınaması geldi: {problems.Count} sorun: ", $"Game test received: {problems.Count} problems: ") + string.Join("; ", problems));
    }

    // Hafızası açık sohbetin Claude oturumunu bilgisayarda Claude Code'da açar (kopya).
    public void OpenOnPc(string chat)
    {
        var k = string.IsNullOrWhiteSpace(chat) ? null : Oturumlar.Get(chat.Trim());
        if (k == null)
        {
            log(Dil.T("Bu sohbetin henüz Claude oturumu yok: hafızası açık sohbette önce bir soru sor.",
                "This chat has no Claude session yet: ask a question in a chat with memory on first."));
            return;
        }
        try
        {
            ClaudeIstemci.OpenSession(config(), k.Id);
            log(Dil.T($"\"{k.Name ?? "Sohbet"}\" Claude Code'da açıldı (kopya; oyundaki sohbet ayrı devam eder).",
                $"\"{k.Name ?? "Chat"}\" opened in Claude Code (a copy; the in-game chat goes on separately)."));
        }
        catch (Exception e)
        {
            log(Dil.T("Oturum açılamadı: ", "Could not open the session: ") + e.Message);
        }
    }

    // ---- Sohbet hafızası ------------------------------------------------------

    // Çok uzayan oturum her soruda yavaşlar ve kullanım hakkını hızlı yer: o noktada
    // yenisi açılır, addon'un gönderdiği son konuşmalar yeni oturuma aktarılır.
    const int MaxSessionTurns = 40;

    // Hafızası açık sohbet (m = true, c = sohbet anahtarı) tek bir gerçek Claude Code
    // oturumunda sürer: ilk soruda açılır, sonrakiler --resume ile devam eder ve
    // geçmişi Claude'un kendisi tutar. Oturum kaybolmuşsa yenisi açılır.
    // Hafıza kapalıysa (ya da eski addon) tek seferlik çağrı + son konuşmalar.
    // Soruyla ekran görüntüsü istendiyse resmi hazırlar. Bulunamazsa soru yine sorulur,
    // Claude'a da görüntünün alınamadığı söylenir.
    public static async Task<string> PrepareShot(Ayarlar cfg, Request req, Action<string> log)
    {
        if (req.Shot <= 0) return null;
        try
        {
            string image = await Ekran.Prepare(cfg.WowDir, req.Shot, req.Id);
            req.ShotState = "var";
            return image;
        }
        catch (Exception e)
        {
            req.ShotState = "yok"; // oyuncuya bunu Claude söyler, cevap dilinde
            log(Dil.T("Ekran görüntüsü eklenemedi: ", "Could not attach the screenshot: ") + e.Message);
            return null;
        }
    }

    public static async Task<ClaudeIstemci.Answer> AskClaude(Ayarlar cfg, Request req, Action<string> log, string image = null,
        Action<string> progress = null, CancellationToken cancel = default)
    {
        // Oyuna gidecek hata metinleri (bulunamadı, giriş, süre doldu) isteğin dilinde yazılır.
        string lang = Dil.Norm(req.Lang);
        if (req.Kind == "tr" || req.Kind == "tren")
        {
            var quick = cfg.Copy();
            quick.Web = false; // çeviri için arama gerekmez, hızlı olsun
            return await ClaudeIstemci.Ask(quick, Istem.TranslateSystem, Istem.Translate(req), progress: progress, cancel: cancel, lang: lang);
        }
        if (req.Kind == "zindan") // zindan kartı: oturumsuz, web araması ayara göre
            return await ClaudeIstemci.Ask(cfg, Istem.System(), Istem.Dungeon(req), progress: progress, cancel: cancel, lang: lang);
        if (!string.IsNullOrEmpty(req.Kind))
            throw new InvalidOperationException(Dil.T(lang, "Uygulama bu istek türünü tanımıyor (" + req.Kind + "): uygulamayı güncelle.",
                "The app does not know this request type (" + req.Kind + "): update WoW AI Bridge."));

        string chat = req.Memory && !string.IsNullOrWhiteSpace(req.Chat) ? req.Chat.Trim() : null;
        if (chat == null)
            return await ClaudeIstemci.Ask(cfg, Istem.System(), Istem.Prompt(req, cfg), imagePath: image, progress: progress, cancel: cancel, lang: lang);

        var known = Oturumlar.Get(chat);
        if (known != null && known.Turns >= MaxSessionTurns)
        {
            log(Dil.T($"Sohbetin Claude oturumu {known.Turns} soruya ulaştı: yeni oturum açılıyor, son konuşmalar aktarılıyor.",
                $"The chat's Claude session reached {known.Turns} questions: opening a new session with the recent conversation."));
            known = null;
        }
        if (known != null)
        {
            try
            {
                var a = await ClaudeIstemci.Ask(cfg, Istem.System(), Istem.Prompt(req, cfg, withHistory: false), known.Id, resume: true,
                    imagePath: image, progress: progress, cancel: cancel, lang: lang);
                Oturumlar.Set(chat, a.SessionId ?? known.Id, known.Turns + 1, req.ChatName);
                return a;
            }
            catch (ClaudeIstemci.SessionMissingException)
            {
                log(Dil.T("Sohbetin Claude oturumu bulunamadı: yeni oturum açılıyor, son konuşmalar aktarılıyor.",
                    "The chat's Claude session was not found: opening a new session with the recent conversation."));
            }
        }
        string id = Guid.NewGuid().ToString();
        var b = await ClaudeIstemci.Ask(cfg, Istem.System(), Istem.Prompt(req, cfg), id, resume: false,
            imagePath: image, progress: progress, cancel: cancel, lang: lang);
        Oturumlar.Set(chat, b.SessionId ?? id, 1, req.ChatName);
        log(Dil.T("Bu sohbet için yeni bir Claude oturumu açıldı (hafıza açık).", "Opened a new Claude session for this chat (memory on)."));
        return b;
    }

    // ---- Harita noktaları -----------------------------------------------------

    const int MaxPoints = 3;
    // Claude'un cevabın sonuna eklediği satırlar: "@nokta <bölge> | <x> | <y> | <etiket>"
    static readonly Regex PointLine = new(@"^[ \t>*•`-]*@nokta\b.*$", RegexOptions.IgnoreCase | RegexOptions.Multiline | RegexOptions.CultureInvariant);
    static readonly Regex PointParts = new(
        @"^[ \t>*•`-]*@nokta\s*:?\s*(?<map>[^|]*?)\s*\|\s*(?<x>-?\d+(?:[.,]\d+)?)\s*\|\s*(?<y>-?\d+(?:[.,]\d+)?)\s*(?:\|(?<label>.*))?$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    // @nokta satırlarını cevaptan ayırır (oyuncu onları görmez). Geçerli olanlar
    // (x ve y 0-100 arası, en fazla 3) liste olarak döner; geçersizler yalnız silinir.
    public static List<MapPoint> ExtractPoints(string text, out string clean)
    {
        var points = new List<MapPoint>();
        clean = PointLine.Replace((text ?? "").Replace("\r", ""), m =>
        {
            var p = PointParts.Match(m.Value.Trim());
            if (p.Success && points.Count < MaxPoints
                && TryCoord(p.Groups["x"].Value, out double x) && TryCoord(p.Groups["y"].Value, out double y))
            {
                string map = PointText(p.Groups["map"].Value);
                if (map != "") points.Add(new MapPoint { Map = map, X = x, Y = y, Label = PointText(p.Groups["label"].Value) });
            }
            return "";
        });
        clean = Regex.Replace(clean, @"[ \t]+\n", "\n").TrimEnd();
        return points;
    }

    // ---- Rehber adımları ve hatırlatmalar ------------------------------------

    const int MaxSteps = 12, MaxReminders = 5;
    // "@adim <metin> | <bölge> | <x> | <y> | <görev>" (yer ve görev boş olabilir)
    static readonly Regex StepLine = new(@"^[ \t>*•`-]*@ad[ıi]m\b[ \t]*:?(?<rest>.*)$", RegexOptions.IgnoreCase | RegexOptions.Multiline | RegexOptions.CultureInvariant);
    // "@hatirlat seviye 20 | metin", "@hatirlat bolge Stormwind City | metin", "@hatirlat dakika 30 | metin"
    static readonly Regex RemindLine = new(@"^[ \t>*•`-]*@hat[ıi]rlat\b.*$", RegexOptions.IgnoreCase | RegexOptions.Multiline | RegexOptions.CultureInvariant);
    static readonly Regex RemindParts = new(
        @"^[ \t>*•`-]*@hat[ıi]rlat\b[ \t]*:?[ \t]*(?<kind>seviye|level|b[öo]lge|zone|dakika|minute|min)\b[ \t]*(?<value>[^|]*?)[ \t]*\|(?<text>.*)$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    public static List<Step> ExtractSteps(string text, out string clean)
    {
        var steps = new List<Step>();
        clean = StepLine.Replace((text ?? "").Replace("\r", ""), m =>
        {
            var parts = m.Groups["rest"].Value.Split('|').Select(s => s.Trim()).ToArray();
            string t = LineText(parts.ElementAtOrDefault(0), 120);
            if (t != "" && steps.Count < MaxSteps)
            {
                var step = new Step { Text = t };
                string map = LineText(parts.ElementAtOrDefault(1), 60);
                if (map != "" && TryCoord(parts.ElementAtOrDefault(2) ?? "", out double x) && TryCoord(parts.ElementAtOrDefault(3) ?? "", out double y))
                {
                    step.Map = map;
                    step.X = x;
                    step.Y = y;
                }
                string quest = LineText(parts.ElementAtOrDefault(4), 80);
                if (quest != "") step.Quest = quest;
                steps.Add(step);
            }
            return "";
        });
        clean = Tidy(clean);
        return steps;
    }

    public static List<Reminder> ExtractReminders(string text, out string clean)
    {
        var list = new List<Reminder>();
        clean = RemindLine.Replace((text ?? "").Replace("\r", ""), m =>
        {
            var p = RemindParts.Match(m.Value.Trim());
            if (!p.Success || list.Count >= MaxReminders) return "";
            string kind = p.Groups["kind"].Value.ToLowerInvariant();
            string value = LineText(p.Groups["value"].Value, 60), body = LineText(p.Groups["text"].Value, 120);
            if (body == "") return "";
            if (kind is "seviye" or "level")
            {
                if (int.TryParse(value, out int level) && level is > 0 and <= 100)
                    list.Add(new Reminder { When = "level", Value = level.ToString(), Text = body });
            }
            else if (kind is "dakika" or "minute" or "min")
            {
                if (int.TryParse(value, out int minutes) && minutes is > 0 and <= 1440)
                    list.Add(new Reminder { When = "time", Value = minutes.ToString(), Text = body });
            }
            else if (value != "")
            {
                list.Add(new Reminder { When = "zone", Value = value, Text = body });
            }
            return "";
        });
        clean = Tidy(clean);
        return list;
    }

    // ---- Makrolar ----------------------------------------------------------------

    const int MaxMacros = 3;
    // "@makro <ad>" satırı, makronun satırları, "@makro-son".
    static readonly Regex MacroStart = new(@"^[ \t>*•`-]*@makro(?![-_ ]?son\b)\b[ \t]*:?[ \t]*(?<name>.*)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    static readonly Regex MacroEnd = new(@"^[ \t>*•`-]*@makro[-_ ]?son\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    static readonly Regex MacroBullet = new(@"^[-*•][ \t]+(?=[/#])", RegexOptions.CultureInvariant);

    // Makro blokları cevaptan ayrılır. Makro satırı "/" ya da "#" ile başlar ve olduğu gibi
    // kalır (kod bloğu çitleri, madde işaretleri, boş satırlar atılır); blok içindeki başka
    // satırlar cevapta kalır. "@makro-son" unutulmuşsa blok makro satırları bitince biter.
    public static List<Macro> ExtractMacros(string text, out string clean)
    {
        var list = new List<Macro>();
        var lines = (text ?? "").Replace("\r", "").Split('\n');
        var keep = new List<string>();
        for (int i = 0; i < lines.Length; i++)
        {
            var start = MacroStart.Match(lines[i]);
            if (!start.Success)
            {
                if (!MacroEnd.IsMatch(lines[i])) keep.Add(lines[i]); // eşi olmayan "@makro-son" atılır
                continue;
            }
            int end = -1;
            for (int j = i + 1; j < lines.Length && !MacroStart.IsMatch(lines[j]); j++)
                if (MacroEnd.IsMatch(lines[j])) { end = j; break; }
            var body = new List<string>();
            int k = i + 1;
            for (; k < lines.Length && (end >= 0 ? k < end : !MacroStart.IsMatch(lines[k])); k++)
            {
                string l = lines[k].Trim();
                if (l.StartsWith("```")) continue;
                l = MacroBullet.Replace(l.Trim('`'), "");
                if (l == "")
                {
                    if (end < 0 && body.Count > 0) break;
                    continue;
                }
                if (!(l.StartsWith("/") || l.StartsWith("#")))
                {
                    if (end < 0) break;
                    keep.Add(lines[k]); // blok içinde açıklama satırı: cevapta kalır
                    continue;
                }
                body.Add(l);
            }
            i = end >= 0 ? end : k - 1;
            if (body.Count > 0 && list.Count < MaxMacros)
            {
                string name = LineText(start.Groups["name"].Value, 16);
                list.Add(new Macro { Name = name == "" ? "Claude" : name, Body = string.Join("\n", body) });
            }
        }
        clean = Tidy(string.Join("\n", keep));
        return list;
    }

    // ---- Eylem çubuğu ------------------------------------------------------------

    // "@cubuk 1 Charge", "@çubuk 2: Heroic Strike", "- @cubuk 10 - Hearthstone"
    static readonly Regex BarLine = new(@"^[ \t>*•`-]*@(?:cubuk|çubuk)\b[ \t]*:?[ \t]*(?<slot>\d{1,2})[ \t]*[.):=-]?[ \t]*(?<name>.*)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    // Yetenek dizilimi satırları cevaptan ayrılır. Tuş 1-12 (0 = 10. tuş); aynı tuş iki kez
    // geçerse ilki kalır. Ad olduğu gibi gider (tırnak, ` ve * atılır); en fazla 12 yuva.
    public static List<BarSlot> ExtractBar(string text, out string clean)
    {
        var list = new List<BarSlot>();
        var keep = new List<string>();
        foreach (var line in (text ?? "").Replace("\r", "").Split('\n'))
        {
            var m = BarLine.Match(line);
            if (!m.Success)
            {
                keep.Add(line);
                continue;
            }
            int slot = int.Parse(m.Groups["slot"].Value);
            if (slot == 0) slot = 10;
            string name = Regex.Replace(m.Groups["name"].Value, @"[`*""“”]", "");
            name = Regex.Replace(name, @"\s+", " ").Trim().TrimEnd('.', ',', ';');
            if (name.Length > 60) name = name[..60].TrimEnd();
            if (slot >= 1 && slot <= 12 && name != "" && list.Count < 12 && !list.Any(b => b.Slot == slot))
                list.Add(new BarSlot { Slot = slot, Name = name });
        }
        clean = Tidy(string.Join("\n", keep));
        return list;
    }

    // Satır içi metin: | ve biçim işaretleri olmadan, tek boşluklu, kısaltılmış.
    static string LineText(string s, int max)
    {
        string t = Regex.Replace(s ?? "", @"[|`*]", " ");
        t = Regex.Replace(t, @"\s+", " ").Trim();
        return t.Length > max ? t[..max].TrimEnd() : t;
    }

    static string Tidy(string text) =>
        Regex.Replace(Regex.Replace(text ?? "", @"[ \t]+\n", "\n"), @"\n{3,}", "\n\n").TrimEnd();

    static bool TryCoord(string s, out double v) =>
        double.TryParse(s.Replace(',', '.'), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out v)
        && v >= 0 && v <= 100;

    static string PointText(string s)
    {
        string t = Regex.Replace(s ?? "", @"[|`*]", " ");
        t = Regex.Replace(t, @"\s+", " ").Trim();
        return t.Length > 60 ? t[..60].TrimEnd() : t;
    }

    // Oyun penceresinde okunacak düz metin. WoW'da | kaçış karakteridir.
    public static string Format(string text, bool ascii)
    {
        string t = (text ?? "").Replace("\r", "");
        t = Regex.Replace(t, @"\*\*|__|`", "");
        t = Regex.Replace(t, @"(?m)^[ \t]*#+[ \t]*", "");
        t = Regex.Replace(t, @"(?m)^[ \t]*[\*•][ \t]+", "- ");
        t = Regex.Replace(t, @"\[([^\]]+)\]\((https?://[^)\s]+)\)", "$1 ($2)");
        t = Regex.Replace(t, @"\n{3,}", "\n\n").Trim();
        t = t.Replace("|", "||");
        return ascii ? ToAscii(t) : t;
    }

    // Oyunda kutu gibi görünen Türkçe harfleri sadeleştirir.
    static string ToAscii(string text)
    {
        const string from = "çÇğĞıİöÖşŞüÜ", to = "cCgGiIoOsSuU";
        string t = text ?? "";
        for (int i = 0; i < from.Length; i++) t = t.Replace(from[i], to[i]);
        return t;
    }

    // Son cevapları bütün posta kutularına yazar.
    public void Publish(Ayarlar cfg)
    {
        string wow = cfg.WowDir;
        if (!Yollar.IsWowDir(wow)) throw new InvalidOperationException(Dil.T("oyun klasörü ayarlı değil", "the game folder is not set"));
        string source;
        lock (gate) source = InboxSource(answers, cfg);
        var bytes = new UTF8Encoding(false).GetBytes(source);
        int written = 0;
        for (int i = 1; i <= Yollar.Slots; i++)
        {
            string dir = Yollar.SlotDir(wow, i);
            if (!Directory.Exists(dir)) continue;
            Dosya.WriteAtomic(Path.Combine(dir, "Inbox.lua"), bytes);
            written++;
        }
        if (written == 0) throw new InvalidOperationException(Dil.T("posta kutuları yok: uygulamada Addon'u kur", "no mailboxes: press Install addon in the app"));
    }

    public static string InboxSource(IEnumerable<StoredAnswer> list, Ayarlar cfg)
    {
        var sb = new StringBuilder();
        sb.Append("-- WoW AI Bridge tarafından yazıldı. Elle değiştirme.\n");
        sb.Append("ClaudeChat_Inbox = {\n");
        sb.Append("  v = 1,\n");
        sb.Append("  updated = ").Append(DateTimeOffset.UtcNow.ToUnixTimeSeconds()).Append(",\n");
        sb.Append("  app = { model = ").Append(Lua(Ayarlar.ModelLabel(cfg.Model))).Append(", web = ").Append(cfg.Web ? "true" : "false").Append(" },\n");
        sb.Append("  answers = {\n");
        foreach (var a in list)
        {
            sb.Append("    { id = ").Append(Lua(a.Id))
              .Append(", ok = ").Append(a.Ok ? "true" : "false")
              .Append(", text = ").Append(Lua(a.Text))
              .Append(", model = ").Append(Lua(a.Model ?? ""))
              .Append(", sec = ").Append(a.Seconds);
            if (a.Points is { Count: > 0 })
            {
                // Bölge adı oyundaki adla eşleşmeli: sadeleştirilmez. Etiket yalnız gösterilir.
                sb.Append(", points = { ");
                foreach (var p in a.Points)
                {
                    sb.Append("{ map = ").Append(Lua(p.Map))
                      .Append(", x = ").Append(p.X.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture))
                      .Append(", y = ").Append(p.Y.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture))
                      .Append(", label = ").Append(Lua(cfg.Ascii ? ToAscii(p.Label) : p.Label))
                      .Append(" }, ");
                }
                sb.Append('}');
            }
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            if (a.Steps is { Count: > 0 })
            {
                // Bölge ve görev adları oyundakiyle eşleşmeli: sadeleştirilmez.
                sb.Append(", steps = { ");
                foreach (var s in a.Steps)
                {
                    sb.Append("{ t = ").Append(Lua(cfg.Ascii ? ToAscii(s.Text) : s.Text));
                    if (s.Map != null && s.X.HasValue && s.Y.HasValue)
                        sb.Append(", map = ").Append(Lua(s.Map))
                          .Append(", x = ").Append(s.X.Value.ToString("0.##", inv))
                          .Append(", y = ").Append(s.Y.Value.ToString("0.##", inv));
                    if (s.Quest != null) sb.Append(", quest = ").Append(Lua(s.Quest));
                    sb.Append(" }, ");
                }
                sb.Append('}');
            }
            if (a.Reminders is { Count: > 0 })
            {
                sb.Append(", reminders = { ");
                foreach (var r in a.Reminders)
                    sb.Append("{ when = ").Append(Lua(r.When))
                      .Append(", v = ").Append(Lua(r.Value))
                      .Append(", t = ").Append(Lua(cfg.Ascii ? ToAscii(r.Text) : r.Text))
                      .Append(" }, ");
                sb.Append('}');
            }
            if (a.Macros is { Count: > 0 })
            {
                // Makro satırları oyuna değiştirilmeden gider (| kaçışı, sadeleştirme yok).
                sb.Append(", macros = { ");
                foreach (var m in a.Macros)
                    sb.Append("{ name = ").Append(Lua(m.Name)).Append(", body = ").Append(Lua(m.Body)).Append(" }, ");
                sb.Append('}');
            }
            if (a.Bar is { Count: > 0 })
            {
                // Yetenek adları oyundaki gibi kalır (sadeleştirme yok): oyun adla arar.
                sb.Append(", bar = { ");
                foreach (var b in a.Bar)
                    sb.Append("{ slot = ").Append(b.Slot).Append(", name = ").Append(Lua(b.Name)).Append(" }, ");
                sb.Append('}');
            }
            sb.Append(" },\n");
        }
        sb.Append("  },\n}\n");
        return sb.ToString();
    }

    static string Lua(string s)
    {
        var sb = new StringBuilder("\"");
        foreach (char c in s ?? "")
        {
            switch (c)
            {
                case '\\': sb.Append("\\\\"); break;
                case '"': sb.Append("\\\""); break;
                case '\n': sb.Append("\\n"); break;
                case '\r': sb.Append("\\r"); break;
                default:
                    if (c < 0x20 || c == 0x7f) sb.Append('\\').Append(((int)c).ToString("000"));
                    else sb.Append(c);
                    break;
            }
        }
        return sb.Append('"').ToString();
    }

    // ---- Zil ve nabız dosyaları ---------------------------------------------

    void Ring(string wow, int index)
    {
        if (index < 1 || index > Yollar.Signals) return;
        string file = Yollar.Signal(wow, index);
        if (File.Exists(file)) Dosya.WriteAtomic(file, Dosya.SilentWav());
    }

    void ResetSignals(string wow)
    {
        if (!Yollar.IsWowDir(wow)) return;
        for (int i = 1; i <= Yollar.Signals; i++)
        {
            string file = Yollar.Signal(wow, i);
            if (File.Exists(file)) Dosya.WriteAtomic(file, Dosya.Empty);
        }
        log(Dil.T("Zil dosyaları sıfırlandı (500 cevap doldu).", "Signal files reset (500 answers reached)."));
    }

    // Uygulama açıkken beat1/beat2 sırayla çalar; oyun buna bakıp "uygulama hazır" der.
    readonly Dictionary<string, bool> reasonWritten = new();
    int beatTicks;

    void Beat()
    {
        try
        {
            string wow = config().WowDir;
            if (!Yollar.IsWowDir(wow) || !File.Exists(Yollar.StatusFile(wow, "st"))) return;
            if (++beatTicks % 20 == 0) reasonWritten.Clear(); // arada biri değiştirdiyse tazele
            foreach (var r in new[] { "need-login", "problem" })
            {
                bool on = r == Reason;
                if (!reasonWritten.TryGetValue(r, out var was) || was != on)
                {
                    Dosya.WriteAtomic(Yollar.StatusFile(wow, r), on ? Dosya.SilentWav() : Dosya.Empty);
                    reasonWritten[r] = on;
                }
            }
            int next = beat == 1 ? 2 : 1;
            // Eskisi önce susar, sonra yenisi çalar: hiçbir an ikisi birden çalmaz.
            Dosya.WriteAtomic(Yollar.StatusFile(wow, $"beat{beat}"), Dosya.Empty);
            Dosya.WriteAtomic(Yollar.StatusFile(wow, $"beat{next}"), Dosya.SilentWav());
            beat = next;
        }
        catch { /* oyun klasörü o an erişilemez */ }
    }

    // Kapanırken hepsi susar: oyun "uygulama kapalı" görür.
    void Silence()
    {
        try
        {
            string wow = config().WowDir;
            if (!Yollar.IsWowDir(wow) || !File.Exists(Yollar.StatusFile(wow, "st"))) return;
            foreach (var name in new[] { "beat1", "beat2", "need-login", "problem" })
                Dosya.WriteAtomic(Yollar.StatusFile(wow, name), Dosya.Empty);
        }
        catch { }
    }

    public void RefreshBeat() => reasonWritten.Clear();

    // ---- Kalıcı cevaplar ----------------------------------------------------

    static List<StoredAnswer> LoadAnswers()
    {
        try
        {
            if (File.Exists(Yollar.AnswersFile))
                return JsonSerializer.Deserialize<List<StoredAnswer>>(File.ReadAllText(Yollar.AnswersFile)) ?? new();
        }
        catch { }
        return new();
    }

    void SaveAnswers()
    {
        Directory.CreateDirectory(Yollar.DataDir);
        Dosya.WriteAtomic(Yollar.AnswersFile, JsonSerializer.Serialize(answers));
    }

    public void Dispose()
    {
        inboxTimer?.Dispose();
        beatTimer?.Dispose();
        queue.Writer.TryComplete();
        Silence();
    }
}

// Claude'a giden metinler. İstemler Türkçe kalır (iç metin); cevabın dili her soruda
// ayrıca söylenir (AnswerLanguage), sistem istemi dil belirtmez.
static class Istem
{
    public const string DefaultSystem =
@"Sen World of Warcraft: Forever oynayan bir oyuncuya oyunun içinden yardım eden bir asistansın. Cevabın oyundaki küçük bir sohbet penceresinde okunacak.

WoW Forever hakkında: Blizzard'ın 4 Kasım 2026'da çıkardığı, Classic (2004) tabanlı ama yeni hikâye ve içerik de ekleyen ayrı bir sürüm. Orijinal 2004 içeriğinin (bölgeler, görevler, NPC'ler) büyük kısmı aynı. Forever'a özgü yeni içerikten ya da bir görevin/NPC'nin yerinden emin değilsen ve web araması açıksa ara (Wowhead, warcraft.wiki.gg). Emin olmadığın şeyi uydurma, emin olmadığını söyle.

Her soruyla birlikte OYUN BAĞLAMI gelir: oyuncunun bölgesi, koordinatı, seviyesi, ırkı, sınıfı, tarafı, hedefi ve görev defteri. Cevabını buna göre ver. ""Bu görev"", ""buradaki"", ""hedefimdeki"" gibi ifadeler bu bağlama işaret eder.

Yazım kuralları:
- Her soruyla birlikte CEVAP DİLİ gelir: cevabı o dilde yaz. Kısa ve net ol.
- Markdown kullanma: yıldız, diyez, tablo, kod bloğu, link yok. Liste gerekiyorsa satır başına ""- "" koy.
- Yer tarif ederken bölge adını ve koordinatı ver (örnek: Elwynn Forest 42, 65) ve oyuncunun şu anki koordinatına göre yönü söyle (kuzeydoğuya, yaklaşık 300 metre gibi).
- Görev, NPC, eşya ve bölge adlarını oyunda göründüğü gibi (genelde İngilizce) yaz; gerekirse yanına cevap dilinde kısa bir açıklama ekle.
- Bot, otomasyon, hile ya da Blizzard kurallarını çiğneyen şeylere yardım etme.";

    // Her soruda giden cevap dili satırı. Kullanıcının kendi sistem istemi "Türkçe yaz"
    // diyebilir; bu satır onu geçer. labels: zindan kartı, satır etiketleri Türkçe kalır.
    public static string AnswerLanguage(string lang, bool labels = false)
    {
        string name = Dil.T(lang, "Türkçe", "İngilizce");
        return labels
            ? $"CEVAP DİLİ: {name}. Satır başındaki etiketler dışında her şeyi {name} yaz (sistem isteminde başka bir dil yazsa bile)."
            : $"CEVAP DİLİ: {name}. Cevabın tamamını {name} yaz (sistem isteminde ya da önceki konuşmada başka bir dil olsa bile).";
    }

    public static string System()
    {
        try
        {
            if (File.Exists(Yollar.SystemPromptFile))
            {
                string text = File.ReadAllText(Yollar.SystemPromptFile, Encoding.UTF8);
                if (!string.IsNullOrWhiteSpace(text)) return text;
            }
        }
        catch { }
        return DefaultSystem;
    }

    // withHistory = false: oturumdan devam ediliyor, önceki konuşma Claude'da zaten var.
    public static string Prompt(Kopru.Request req, Ayarlar cfg, bool withHistory = true)
    {
        var sb = new StringBuilder();
        if (withHistory && req.History is { Count: > 0 })
        {
            sb.AppendLine("Önceki konuşma (eskiden yeniye):");
            foreach (var t in req.History)
                sb.Append(t.Role == "claude" ? "Sen: " : "Oyuncu: ").AppendLine(t.Text);
            sb.AppendLine();
        }
        sb.AppendLine("OYUN BAĞLAMI (addon'un şu an okuduğu bilgiler):");
        sb.AppendLine(string.IsNullOrWhiteSpace(req.Context) ? "bilinmiyor" : req.Context);
        sb.AppendLine();
        if (!string.IsNullOrWhiteSpace(req.Death))
        {
            sb.AppendLine("ÖLÜM KAYDI (addon'un oyuncunun son ölümünden kaydettikleri; nedeni buna bakarak açıkla):");
            sb.AppendLine(req.Death);
            sb.AppendLine();
        }
        sb.Append("CEVAP UZUNLUĞU: ").AppendLine(cfg.Length switch
        {
            "kisa" => "En fazla 2-3 kısa satır.",
            "detayli" => "Gerekirse 10-15 satıra kadar ayrıntılı anlat.",
            _ => "Genelde 3-6 satır.",
        });
        if (!cfg.Web) sb.AppendLine("Web araması kapalı: yalnız bildiklerinle cevap ver.");
        if (req.ShotState == "var")
            sb.AppendLine("EKRAN GÖRÜNTÜSÜ: Oyuncu bu soruyla oyun ekranının bir görüntüsünü ekledi (bu mesajdaki resim). Cevaplarken ona bak: ekrandaki pencereleri, yazıları, eşya/yetenek bilgilerini, haritayı ve hedefi kullan. Claude sohbet penceresi görüntü alınırken gizlendi.");
        else if (req.ShotState == "yok")
            sb.AppendLine("EKRAN GÖRÜNTÜSÜ: Oyuncu bir ekran görüntüsü eklemek istedi ama görüntü alınamadı. Cevabının başında bunu tek kısa cümleyle söyle, sonra bağlama göre cevap ver.");
        sb.AppendLine();
        sb.Append("OYUNCUNUN SORUSU: ").AppendLine(req.Question);
        sb.AppendLine(AnswerLanguage(req.Lang)); // sorunun hemen altında: gözden kaçmasın
        sb.AppendLine();
        sb.AppendLine(req.Guide ? GuideRule : PointsRule);
        sb.AppendLine();
        sb.AppendLine(RemindRule);
        sb.AppendLine();
        sb.AppendLine(MacroRule);
        sb.AppendLine();
        sb.AppendLine(BarRule);
        return sb.ToString();
    }

    // Her soruda: yetenek dizilimi önerilirse oyunda tek tıkla eylem çubuğuna dizilir.
    const string BarRule =
@"EYLEM ÇUBUĞU (yalnız oyuncuya bir yetenek dizilimi, rotasyon ya da ""1'e şunu, 2'ye bunu koy"" türü bir tuş düzeni önerirsen; oyuncu bu satırları görmez, addon tek tıkla bu yetenekleri ana eylem çubuğundaki tuşlara yerleştirir ve eski düzeni yedekler):
@cubuk <tuş, 1-12> <büyü, eşya ya da makro adı>
Örnek:
@cubuk 1 Charge
@cubuk 2 Heroic Strike
- Yalnız oyuncunun bu seviyede ve sınıfta bildiği büyüleri yaz. Adları OYUN BAĞLAMI'ndaki istemci diline göre, oyunda göründüğü gibi yaz (enUS ise İngilizce); rütbe ya da açıklama ekleme.
- Bu cevapta @makro ile yazdığın bir makronun adını da bir tuşa koyabilirsin.
- Dizilimi cevabında kısaca metin olarak da anlat (hangi tuş ne zaman). En fazla 12 satır; oyuncu istemedikçe ve dizilim önermedikçe @cubuk yazma.";

    // Her soruda: makro istenirse oyunda tek tıkla oluşturulur.
    const string MacroRule =
@"MAKRO (yalnız oyuncu makro isterse ya da önerdiğin şey bir makroyla çok daha kolay olacaksa; oyuncu bu satırları metin olarak görmez, addon makroyu tek tıkla oluşturur ve satırlarını gösterir):
@makro <kısa ad, en fazla 16 harf>
#showtooltip
/cast <büyü adı>
@makro-son
- Makro en fazla 255 karakter. Komutlar İngilizce: /cast, /use, /target, /startattack, /castsequence, #showtooltip; koşullar [mod:shift], [@mouseover,harm] gibi.
- Büyü, eşya ve NPC adlarını OYUN BAĞLAMI'ndaki istemci diline göre yaz (enUS ise İngilizce adlar).
- Cevabında makronun ne yaptığını kısaca anlat, makro satırlarını metinde ayrıca tekrarlama. En fazla 3 makro.";

    // Zindan kartı: oyunda ekranın kenarındaki küçük kart; satır başındaki etiketler renklenir.
    public static string Dungeon(Kopru.Request req)
    {
        var sb = new StringBuilder();
        sb.AppendLine("OYUN BAĞLAMI (addon'un şu an okuduğu bilgiler):");
        sb.AppendLine(string.IsNullOrWhiteSpace(req.Context) ? "bilinmiyor" : req.Context);
        sb.AppendLine();
        sb.Append("ZİNDAN: ").AppendLine(req.Question);
        sb.AppendLine(AnswerLanguage(req.Lang, labels: true));
        sb.AppendLine();
        sb.AppendLine(DungeonRule);
        return sb.ToString();
    }

    // Etiketler addon'un ayrıştırdığı anahtarlar: her dilde Türkçe yazılır, addon gösterirken çevirir.
    const string DungeonRule =
@"Bu zindan için oyunda ekranın kenarında duracak kısa bir ZİNDAN KARTI hazırla. Yalnız kartı yaz: önsöz, başlık ya da kapanış cümlesi yok. Her satır aşağıdaki etiketlerden biriyle başlar; en fazla 16 satır, her satır tek satır ve kısa (110 harften az).
Etiketleri (Özet:, Boss:, Dikkat:, Ganimet:, Görev:, İpucu:) cevap dili ne olursa olsun tam burada yazıldığı gibi yaz, çevirme; satırın geri kalanını cevap dilinde yaz:
Özet: <seviye aralığı, kaç boss, ortalama süre, girişin yeri>
Boss: <boss adı> - <tek satırlık taktik>   (önemli her boss için bir satır, karşılaşma sırasıyla)
Dikkat: <tuzak, tehlikeli grup, kaçınılacak şey>
Ganimet: <oyuncunun sınıfı için değerli eşya> (<hangi boss>)
Görev: <bu zindanla ilgili görev> - <ne yapılacak; oyuncunun defterinde yoksa nereden alınır>
İpucu: <oyuncunun sınıfına, seviyesine ve grubuna göre kısa öneri>
- Markdown yok. Boss, eşya ve görev adlarını oyunda göründüğü gibi (genelde İngilizce) yaz.
- Emin olmadığın bilgiyi yazma. Zindanı tanımıyorsan tek satır yaz: Özet: <ne bildiğin ya da bilmediğin>.
- @nokta, @adim, @hatirlat, @makro, @cubuk satırı ekleme.";

    // Rehber modu: adımlar oyunda ekranın kenarında liste olur.
    const string GuideRule =
@"REHBER MODU (oyuncu adım adım plan istedi; oyuncu bu satırları görmez, addon onları ekranın kenarında adım listesine çevirir):
Planı cevabında birkaç satırla anlat, sonra cevabın en sonuna yapılış sırasıyla her adım için bir satır ekle (en fazla 10):
@adim <cevap dilinde kısa adım, en fazla 80 harf> | <bölge adı> | <x> | <y> | <ilgili görevin adı>
Örnek (Türkçe cevapta): @adim Marshal Dughan'dan Wolves Across the Border'ı al | Elwynn Forest | 42.1 | 65.9 | Wolves Across the Border
- Yeri belli olmayan adımda bölge, x ve y boş kalsın: @adim Hearthstone'u Goldshire'a bağla | | | |
- Adım metnini cevap dilinde yaz (örnekler Türkçe cevap içindir); @adim kelimesi her dilde aynen kalır.
- Görev adını oyunda göründüğü gibi yaz; adım bir görevle ilgili değilse boş bırak.
- Rehber modunda @nokta satırı ekleme: yerler adımlarda.";

    // Her soruda: oyuncu isterse hatırlatma kurulur.
    const string RemindRule =
@"HATIRLATMA (yalnız oyuncu açıkça bir şeyi hatırlatmanı isterse; oyuncu bu satırı görmez):
Cevabın en sonuna şu satırlardan birini ekle, addon zamanı gelince hatırlatır:
@hatirlat seviye <N> | <cevap dilinde kısa hatırlatma metni>
@hatirlat bolge <oyundaki bölge adı> | <cevap dilinde kısa hatırlatma metni>
@hatirlat dakika <N> | <cevap dilinde kısa hatırlatma metni>
@hatirlat, seviye, bolge ve dakika kelimeleri her dilde aynen kalır.
Cevabında hatırlatmayı kurduğunu tek cümleyle söyle. İstenmediyse hiç ekleme.";

    // Çeviri: oyun sohbetine uygun, kısa ve tek satır.
    public const string TranslateSystem =
@"Sen World of Warcraft oyuncuları için oyun içi sohbet mesajlarını çeviren bir çevirmensin.
Yalnız çeviriyi yazarsın: tek satır, tırnak yok, açıklama ya da önsöz yok.
Oyun terimlerini ve kısaltmalarını (LF, LFG, LFM, WTS, WTB, inc, oom, brb, afk, ty, np, gz, CC, DPS, tank, heal, pull, wipe, ninja gibi) bilirsin.";

    // "tren": oyuncunun yazdığını İngilizce sohbete (kaynak dil Türkçe olmayabilir).
    // "tr": gelen sohbet mesajını oyuncunun diline (req.Lang: Türkçe ya da İngilizce).
    public static string Translate(Kopru.Request req)
    {
        if (req.Kind == "tren")
            return "Şu metni (hangi dilde yazılmış olursa olsun) WoW oyuncularının sohbette yazdığı doğal ve kısa İngilizceye çevir; yerindeyse yaygın oyun kısaltmalarını kullan. Metin zaten İngilizceyse sohbete uygun biçimde düzeltip yaz.\n\nMETİN: " + req.Question;
        string from = string.IsNullOrWhiteSpace(req.From) ? "" : $" (yazan: {req.From.Trim()})";
        string to = Dil.T(req.Lang, "Türkçeye", "İngilizceye"), inLang = Dil.T(req.Lang, "Türkçede", "İngilizcede"), already = Dil.T(req.Lang, "Türkçeyse", "İngilizceyse");
        return $"Şu oyun içi sohbet mesajını {to} çevir{from}. Kısaltmaları {inLang} anlaşılır yaz, gerekirse parantez içinde çok kısa aç. Mesaj zaten {already} anlamını kısaca yaz.\n\nMESAJ: " + req.Question;
    }

    // Sistem istemi kullanıcı tarafından değiştirilebilir; bu kural her soruda gider.
    const string PointsRule =
@"HARİTA NOKTALARI (oyuncu bu satırları görmez, addon onları haritada düğmeye çevirir):
Cevabın oyuncuyu belirli bir yere yönlendiriyorsa (NPC, görev hedefi, mağara girişi gibi), cevabın en sonuna her yer için bir satır ekle:
@nokta <bölge adı> | <x> | <y> | <cevap dilinde kısa etiket>
Örnek: @nokta Elwynn Forest | 42.1 | 65.9 | Marshal Dughan
- Bölge adını OYUN BAĞLAMI'nda ya da oyunda göründüğü gibi yaz.
- En fazla 3 satır. Belirli bir yer yoksa hiç ekleme.
- Koordinatları normal metinde de yazmaya devam et; bu satırlar yalnız ek.";
}
