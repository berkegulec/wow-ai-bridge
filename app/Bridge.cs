using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using System.Threading.Channels;

namespace WowAiBridge;

// Köprünün çekirdeği: oyundan gelen soruları toplar (görünmez ses ya da pano),
// Claude'a sorar, cevabı posta kutularına yazar ve zili çalar. Ayrıca oyunun
// "uygulama açık mı" sorusu için nabız dosyalarını günceller.
// Oyun tarafı: ClaudeChat\Bridge.lua.
class Bridge : IDisposable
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
        // "tren" = oyuncunun yazdığını İngilizce sohbete çevir, "cevap" = translate an incoming
        // message and suggest up to three English replies (@yanit).
        [JsonPropertyName("kind")] public string Kind { get; set; }
        [JsonPropertyName("from")] public string From { get; set; }        // çevrilecek mesajı yazan
        // "cevap": the chat the message came from (whisper, party, raid, instance, guild, officer, say, yell, channel).
        [JsonPropertyName("ch")] public string Channel { get; set; }
        [JsonPropertyName("g")] public bool Guide { get; set; }            // rehber modu: @adim satırları istenir
        [JsonPropertyName("cn")] public string ChatName { get; set; }      // oyundaki sohbetin adı (oturum listesi için)
        [JsonPropertyName("death")] public string Death { get; set; }      // son ölümün kaydı ("neden öldüm?")
        [JsonPropertyName("nf")] public bool NoFollow { get; set; }        // oyunda "Takip soruları" kapalı: @sor kuralı gitmez
        [JsonPropertyName("tri")] public bool Triage { get; set; }         // "Görev defterimi ayıkla": the @gorev (triage) rule is sent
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
        public List<string> Follow { get; set; }   // cevabın altında tek tıkla sorulacak takip soruları (yoksa null)
        public List<TriageTag> Triage { get; set; } // quest log triage tags (@gorev; null if none)
        public List<Reply> Replies { get; set; }   // "cevap": suggested English replies (@yanit; null if none)
        public List<TalentStep> TalentPlan { get; set; } // talent plan steps (@yetenek; null if none)
        // Hafızası açık sohbette oturumun durumu (oyundaki Hafıza düğmesi): bağlam, özet sınırı
        // (0 = kapalı), bu cevaptan sonra özet başladı mı, oturumun özet sayısı ve son özetin
        // önceki/sonraki boyu (token). Tok 0 ise hiçbiri oyuna yazılmaz.
        public int Tok { get; set; }
        public int Lim { get; set; }
        public bool Cmp { get; set; }
        public int Sums { get; set; }
        public int SumFrom { get; set; }
        public int SumTo { get; set; }
    }

    // Quest log triage: the quest's ID, its tag (now, later, group, drop) and a short reason.
    // A talent plan step: at this level, this talent reaches this rank.
    public class TalentStep
    {
        public int Level { get; set; }
        public string Name { get; set; }
        public int Rank { get; set; }
    }

    // A suggested reply for the chat: the English line and, for a Turkish player, its meaning.
    public class Reply
    {
        public string Text { get; set; }
        public string Meaning { get; set; }
    }

    public class TriageTag
    {
        public int Id { get; set; }
        public string Tag { get; set; }
        public string Note { get; set; }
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

    // Context: hafızası açık sohbette oturumun son sorudaki bağlamı (token), değilse 0.
    public record Activity(DateTime At, string Question, string Answer, bool Ok, string Model, double Seconds, string Source, int Context = 0);

    const int KeepAnswers = 10;
    static readonly Regex Message = new(@"CLCH:([^:\s]+):(\d+)/(\d+):([A-Za-z0-9+/=\s]*)", RegexOptions.CultureInvariant);

    readonly Func<AppSettings> config;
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

    public Bridge(Func<AppSettings> config, Action<string> log)
    {
        this.config = config;
        this.log = log;
        answers = LoadAnswers();
    }

    public void Start()
    {
        Directory.CreateDirectory(Paths.TtsInbox);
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
            Directory.CreateDirectory(Paths.TtsInbox);
            foreach (var file in Directory.GetFiles(Paths.TtsInbox, "*.txt").OrderBy(f => f, StringComparer.Ordinal))
            {
                string text;
                try { text = File.ReadAllText(file, Encoding.UTF8); } catch { continue; }
                try { File.Delete(file); } catch { }
                Feed(text, "ses");
            }
        }
        catch (Exception e)
        {
            log(Locale.T("Ses gelen kutusu okunamadı: ", "Could not read the voice inbox: ") + e.Message);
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
            log(Locale.T("Bozuk soru mesajı atlandı: ", "Skipped a broken question message: ") + e.Message);
        }
        return true;
    }

    // Oyundan gelen komutlar: Claude'a sorulmaz, kuyruğa girmez, zil çalmaz.
    void RunCommand(Request req)
    {
        switch (req.Command)
        {
            case "oku": // ses, metnin diline (Lang) göre seçilir
                string text = Speech.Clean(req.Text);
                Speech.Speak(text, config(), e => log(Locale.T("Sesli okunamadı: ", "Could not read aloud: ") + e), req.Lang);
                log(text == "" ? Locale.T("Sesli okuma: okunacak metin boş.", "Reading aloud: the text is empty.")
                    : Locale.T($"Sesli okunuyor ({text.Length} karakter).", $"Reading aloud ({text.Length} characters)."));
                break;
            case "sus":
                Speech.Stop();
                log(Locale.T("Sesli okuma durduruldu.", "Reading aloud stopped."));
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
                log(Locale.T("Bilinmeyen komut atlandı: ", "Skipped an unknown command: ") + req.Command);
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
            ?? throw new InvalidDataException(Locale.T("boş istek", "empty request"));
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
            ClaudeClient.Answer answer = null;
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
                var reminders = ExtractReminders(clean, out clean, req.Lang);
                var macros = ExtractMacros(clean, out clean);
                var bar = ExtractBar(clean, out clean);
                // Yan isteklerde (çeviri, zindan kartı) @sor yok: çevrilen mesajdaki satıra dokunulmaz.
                var follow = string.IsNullOrEmpty(req.Kind) ? ExtractFollow(clean, out clean) : new List<string>();
                var triage = string.IsNullOrEmpty(req.Kind) ? ExtractTriage(clean, out clean) : new List<TriageTag>();
                var replies = req.Kind == "cevap" ? ExtractReplies(clean, out clean) : new List<Reply>();
                var talents = string.IsNullOrEmpty(req.Kind) ? ExtractTalentPlan(clean, out clean) : new List<TalentStep>();
                stored = new StoredAnswer
                {
                    Id = req.Id, Ok = true, Text = Format(clean, cfg.Ascii),
                    Model = answer.Model, Seconds = (int)Math.Round(answer.Seconds),
                    Points = points.Count > 0 ? points : null,
                    Steps = steps.Count > 0 ? steps : null,
                    Reminders = reminders.Count > 0 ? reminders : null,
                    Macros = macros.Count > 0 ? macros : null,
                    Bar = bar.Count > 0 ? bar : null,
                    Follow = follow.Count > 0 ? follow : null,
                    Triage = triage.Count > 0 ? triage : null,
                    Replies = replies.Count > 0 ? replies : null,
                    TalentPlan = talents.Count > 0 ? talents : null,
                };
                spoken = string.IsNullOrEmpty(req.Kind) ? Format(clean, false) : null; // çeviri sesli okunmaz
                string memoryChat = req.Memory && string.IsNullOrEmpty(req.Kind) && !string.IsNullOrWhiteSpace(req.Chat) ? req.Chat.Trim() : null;
                if (memoryChat != null && answer.Context > 0)
                {
                    var k = Sessions.Get(memoryChat);
                    stored.Tok = answer.Context;
                    stored.Lim = cfg.CompactAt;
                    stored.Cmp = Compactor.IsRunning(memoryChat); // AskClaude cevaptan hemen sonra başlatır
                    stored.Sums = k?.Compactions ?? 0;
                    stored.SumFrom = k?.CompactFrom ?? 0;
                    stored.SumTo = k?.CompactTo ?? 0;
                }
            }
            catch (OperationCanceledException) when (cancel.IsCancellationRequested)
            {
                // Oyun bu cevabı göstermez; zil yine çalar ki sıradaki cevaplar kaymasın.
                stored = new StoredAnswer { Id = req.Id, Ok = false, Text = Locale.T(req.Lang, "İptal edildi.", "Canceled.") };
                log(Locale.T("Soru oyundan iptal edildi.", "The question was canceled in the game."));
            }
            catch (Exception e)
            {
                // Hata metni oyunda görünür: AskClaude ve ClaudeClient onu isteğin dilinde yazar.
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
                    Speech.Speak(spoken, cfg, e => log(Locale.T("Sesli okunamadı: ", "Could not read aloud: ") + e), req.Lang);
            }
            catch (Exception e)
            {
                log(Locale.T("Cevap oyuna yazılamadı: ", "Could not write the answer to the game: ") + e.Message);
            }
            Busy = false;
            var activity = new Activity(DateTime.Now, req.Question, stored.Text, stored.Ok, stored.Model, answer?.Seconds ?? 0, req.Source, answer?.Context ?? 0);
            try { History.Append(activity); }
            catch (Exception e) { log(Locale.T("Soru geçmişine yazılamadı: ", "Could not write to the question history: ") + e.Message); }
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
            string file = Paths.StatusFile(wow, "web");
            if (Paths.IsWowDir(wow) && File.Exists(file))
                FileUtil.WriteAtomic(file, web ? FileUtil.SilentWav() : FileUtil.Empty);
        }
        catch { /* oyun klasörü o an erişilemez */ }
    }

    // Oyundaki /claude test: sonuç %APPDATA%\ClaudeChat\game-test.txt dosyasına eklenir,
    // sorunlar günlüğe yazılır. Dosya büyürse yalnız son kısmı kalır.
    public void SaveGameTest(string text)
    {
        text = (text ?? "").Replace("\r", "").Trim();
        if (text == "") return;
        var lines = text.Split('\n');
        try
        {
            Directory.CreateDirectory(Paths.DataDir);
            string file = Paths.GameTestFile;
            string old = File.Exists(file) ? File.ReadAllText(file, Encoding.UTF8) : "";
            if (old.Length > 60000) old = old[^40000..];
            FileUtil.WriteAtomic(file, old + $"=== {DateTime.Now:dd.MM.yyyy HH:mm:ss} ===\n{text}\n\n");
        }
        catch (Exception e)
        {
            log(Locale.T("Oyun sınaması kaydedilemedi: ", "Could not save the game test: ") + e.Message);
        }
        if (lines.Length == 1)
        {
            log(Locale.T("Oyun sınaması: ", "Game test: ") + lines[0]);
            return;
        }
        // Addon İngilizce arayüzde "[problem]" de yazabilir.
        var problems = lines.Select(l => l.StartsWith("[sorun]") ? l["[sorun]".Length..] : l.StartsWith("[problem]") ? l["[problem]".Length..] : null)
            .Where(l => l != null).Select(l => l.Trim()).ToList();
        log(problems.Count == 0
            ? Locale.T($"Oyun sınaması geldi: {lines.Length} madde, sorun yok ({Path.GetFileName(Paths.GameTestFile)}).", $"Game test received: {lines.Length} items, no problems ({Path.GetFileName(Paths.GameTestFile)}).")
            : Locale.T($"Oyun sınaması geldi: {problems.Count} sorun: ", $"Game test received: {problems.Count} problems: ") + string.Join("; ", problems));
    }

    // Hafızası açık sohbetin Claude oturumunu bilgisayarda Claude Code'da açar (kopya).
    public void OpenOnPc(string chat)
    {
        var k = string.IsNullOrWhiteSpace(chat) ? null : Sessions.Get(chat.Trim());
        if (k == null)
        {
            log(Locale.T("Bu sohbetin henüz Claude oturumu yok: hafızası açık sohbette önce bir soru sor.",
                "This chat has no Claude session yet: ask a question in a chat with memory on first."));
            return;
        }
        try
        {
            ClaudeClient.OpenSession(config(), k.Id);
            log(Locale.T($"\"{k.Name ?? "Sohbet"}\" Claude Code'da açıldı (kopya; oyundaki sohbet ayrı devam eder).",
                $"\"{k.Name ?? "Chat"}\" opened in Claude Code (a copy; the in-game chat goes on separately)."));
        }
        catch (Exception e)
        {
            log(Locale.T("Oturum açılamadı: ", "Could not open the session: ") + e.Message);
        }
    }

    // ---- Sohbet hafızası ------------------------------------------------------

    // Soruyla ekran görüntüsü istendiyse resmi hazırlar. Bulunamazsa soru yine sorulur,
    // Claude'a da görüntünün alınamadığı söylenir.
    public static async Task<string> PrepareShot(AppSettings cfg, Request req, Action<string> log)
    {
        if (req.Shot <= 0) return null;
        try
        {
            string image = await ScreenCapture.Prepare(cfg.WowDir, req.Shot, req.Id);
            req.ShotState = "var";
            return image;
        }
        catch (Exception e)
        {
            req.ShotState = "yok"; // oyuncuya bunu Claude söyler, cevap dilinde
            log(Locale.T("Ekran görüntüsü eklenemedi: ", "Could not attach the screenshot: ") + e.Message);
            return null;
        }
    }

    public static async Task<ClaudeClient.Answer> AskClaude(AppSettings cfg, Request req, Action<string> log, string image = null,
        Action<string> progress = null, CancellationToken cancel = default)
    {
        // Oyuna gidecek hata metinleri (bulunamadı, giriş, süre doldu) ve istemler isteğin dilinde.
        string lang = Locale.Norm(req.Lang);
        if (req.Kind == "tr" || req.Kind == "tren")
        {
            var quick = cfg.Copy();
            quick.Web = false; // çeviri için arama gerekmez, hızlı olsun
            return await ClaudeClient.Ask(quick, Prompts.TranslateSystemFor(lang), Prompts.Translate(req), progress: progress, cancel: cancel, lang: lang);
        }
        if (req.Kind == "cevap") // translate + suggest replies: quick, no web, no session
        {
            var quick = cfg.Copy();
            quick.Web = false;
            return await ClaudeClient.Ask(quick, Prompts.ReplySystemFor(lang), Prompts.Reply(req), progress: progress, cancel: cancel, lang: lang);
        }
        if (req.Kind == "zindan") // zindan kartı: oturumsuz, web araması ayara göre
            return await ClaudeClient.Ask(cfg, Prompts.System(lang), Prompts.Dungeon(req), progress: progress, cancel: cancel, lang: lang);
        if (!string.IsNullOrEmpty(req.Kind))
            throw new InvalidOperationException(Locale.T(lang, "Uygulama bu istek türünü tanımıyor (" + req.Kind + "): uygulamayı güncelle.",
                "The app does not know this request type (" + req.Kind + "): update WoW AI Bridge."));

        string chat = req.Memory && !string.IsNullOrWhiteSpace(req.Chat) ? req.Chat.Trim() : null;
        if (chat == null)
        {
            var one = await ClaudeClient.Ask(cfg, Prompts.System(lang), Prompts.Prompt(req, cfg), imagePath: image, progress: progress, cancel: cancel, lang: lang);
            // Hafızası kapatılmış ama oturumu olan sohbet: konuşulan, hafıza açılınca oturuma aktarılır.
            if (!req.Memory && !string.IsNullOrWhiteSpace(req.Chat))
                Sessions.AddMissed(req.Chat.Trim(), req.Question, one.Text);
            return one;
        }

        await Compactor.Enter(chat, log, cancel);
        ClaudeClient.Answer answer;
        try
        {
            answer = await AskInSession(cfg, req, chat, lang, log, image, progress, cancel);
        }
        finally
        {
            Compactor.Leave(chat);
        }
        Compactor.AfterAnswer(cfg, chat, log);
        return answer;
    }

    // Hafızası açık sohbet (m = true, c = sohbet anahtarı) tek bir gerçek Claude Code
    // oturumunda sürer: ilk soruda açılır, sonrakiler --resume ile devam eder ve
    // geçmişi Claude'un kendisi tutar. Oturum kaybolmuşsa yenisi açılır, addon'un
    // gönderdiği son konuşmalar ona aktarılır. Oturum büyüyünce Compactor özetler.
    // Hafıza kapalıysa (ya da eski addon) tek seferlik çağrı + son konuşmalar.
    static async Task<ClaudeClient.Answer> AskInSession(AppSettings cfg, Request req, string chat, string lang, Action<string> log,
        string image, Action<string> progress, CancellationToken cancel)
    {
        var known = Sessions.Get(chat);
        if (known != null)
        {
            try
            {
                var a = await ClaudeClient.Ask(cfg, Prompts.System(lang), Prompts.Prompt(req, cfg, withHistory: false, missed: known.Missed), known.Id, resume: true,
                    imagePath: image, progress: progress, cancel: cancel, lang: lang);
                Sessions.Set(chat, a.SessionId ?? known.Id, known.Turns + 1, req.ChatName, a.Context, a.Window, lang);
                return a;
            }
            catch (ClaudeClient.SessionMissingException)
            {
                log(Locale.T("Sohbetin Claude oturumu bulunamadı: yeni oturum açılıyor, son konuşmalar aktarılıyor.",
                    "The chat's Claude session was not found: opening a new session with the recent conversation."));
            }
        }
        string id = Guid.NewGuid().ToString();
        var b = await ClaudeClient.Ask(cfg, Prompts.System(lang), Prompts.Prompt(req, cfg), id, resume: false,
            imagePath: image, progress: progress, cancel: cancel, lang: lang);
        Sessions.Set(chat, b.SessionId ?? id, 1, req.ChatName, b.Context, b.Window, lang);
        log(Locale.T("Bu sohbet için yeni bir Claude oturumu açıldı (hafıza açık).", "Opened a new Claude session for this chat (memory on)."));
        return b;
    }

    // Oturumlar penceresindeki "Şimdi özetle".
    public bool CompactNow(string chat)
    {
        if (string.IsNullOrWhiteSpace(chat) || Sessions.Get(chat.Trim()) == null) return false;
        return Compactor.Start(config(), chat.Trim(), log, auto: false);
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
        @"^[ \t>*•`-]*@hat[ıi]rlat\b[ \t]*:?[ \t]*(?<kind>seviye|level|b[öo]lge|zone|dakika|minute|min|para|money|gold)\b[ \t]*(?<value>[^|]*?)[ \t]*\|(?<text>.*)$",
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

    // A money amount in copper: "90a", "1a 50g", "75g 20b" (altın, gümüş, bakır) or "90g",
    // "1g 50s", "20c" (gold, silver, copper); words (altın/gold...) too; a bare number is gold.
    // "g" alone is gümüş when there is an a or b, gold when there is an s or c; otherwise the
    // request's language decides (Turkish: gümüş). 0 when it cannot be read.
    public static long ParseMoney(string text, string lang = null)
    {
        string t = (text ?? "").ToLowerInvariant().Replace(",", " ").Replace("altın", "a").Replace("altin", "a").Replace("gümüş", "gu")
            .Replace("gumus", "gu").Replace("bakır", "b").Replace("bakir", "b").Replace("gold", "go").Replace("silver", "s").Replace("copper", "c");
        var parts = Regex.Matches(t, @"(\d+)\s*(gu|go|[agbsc])?");
        if (parts.Count == 0 || Regex.Replace(t, @"(\d+)\s*(gu|go|[agbsc])?|[\s.]", "") != "") return 0;
        bool tr = parts.Any(m => m.Groups[2].Value is "a" or "b" or "gu");
        bool en = parts.Any(m => m.Groups[2].Value is "s" or "c" or "go");
        if (!tr && !en) tr = !Locale.IsEn(lang);
        long total = 0;
        foreach (Match m in parts)
        {
            if (!long.TryParse(m.Groups[1].Value, out long n) || n > 10_000_000) return 0;
            string u = m.Groups[2].Value;
            long unit = u switch
            {
                "a" or "go" => 10000,
                "gu" or "s" => 100,
                "b" or "c" => 1,
                "g" => tr && !en ? 100 : 10000,
                _ => 10000,
            };
            total += n * unit;
        }
        return total > 0 && total <= 100_000_000_000 ? total : 0;
    }

    public static List<Reminder> ExtractReminders(string text, out string clean, string lang = null)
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
            else if (kind is "para" or "money" or "gold")
            {
                long copper = ParseMoney(value, lang); // the addon gets copper
                if (copper > 0)
                    list.Add(new Reminder { When = "money", Value = copper.ToString(), Text = body });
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

    // ---- Takip soruları ----------------------------------------------------------

    // "@sor Hangi yiyecekleri sever?", "- @sor: `Where is the trainer?`"
    static readonly Regex FollowLine = new(@"^[ \t>*•`-]*@sor\b[ \t]*:?[ \t]*(?<q>.*)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    public const int MaxFollow = 3, FollowChars = 80;

    // Takip sorusu satırları cevaptan ayrılır (fazlası da silinir); oyunda cevabın altında
    // tek tıkla sorulan bağlantı olurlar. En fazla 3, her biri en fazla 80 harf; tırnak,
    // biçim işaretleri ve aynı sorunun tekrarı atılır.
    public static List<string> ExtractFollow(string text, out string clean)
    {
        var list = new List<string>();
        var keep = new List<string>();
        foreach (var line in (text ?? "").Replace("\r", "").Split('\n'))
        {
            var m = FollowLine.Match(line);
            if (!m.Success)
            {
                keep.Add(line);
                continue;
            }
            string q = LineText(m.Groups["q"].Value, 200).Trim('"', '“', '”', '\'', ' ');
            if (q.Length > FollowChars) q = q[..FollowChars].TrimEnd();
            if (q != "" && list.Count < MaxFollow && !list.Any(x => string.Equals(x, q, StringComparison.OrdinalIgnoreCase)))
                list.Add(q);
        }
        clean = Tidy(string.Join("\n", keep));
        return list;
    }

    // ---- Quest log triage -----------------------------------------------------------

    // "@gorev 4812 | grup | Elite; take 3 people", "- @görev: 4812 | later | too far"
    static readonly Regex TriageLine = new(@"^[ \t>*•`-]*@(?:gorev|görev)\b[ \t]*:?[ \t]*(?<rest>.*)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    public const int MaxTriage = 30, TriageNote = 80;

    // simdi / sonra / grup / birak (Turkish letters too) and the English words -> now / later / group / drop.
    static string TriageTagName(string s)
    {
        string t = (s ?? "").Trim().Trim('[', ']', '"', '\'', '.', '*', '`').ToLowerInvariant()
            .Replace("ş", "s").Replace("ı", "i").Replace("i̇", "i");
        return t switch
        {
            "simdi" or "now" => "now",
            "sonra" or "later" => "later",
            "grup" or "group" => "group",
            "birak" or "drop" or "abandon" => "drop",
            _ => null,
        };
    }

    // Triage lines are taken out of the answer (broken ones too); the addon shows the tags in its
    // quest menu, guide and context. The quest ID must be a number and the tag one of the four;
    // a quest named twice keeps its first tag. At most 30, the reason at most 80 characters.
    public static List<TriageTag> ExtractTriage(string text, out string clean)
    {
        var list = new List<TriageTag>();
        var keep = new List<string>();
        foreach (var line in (text ?? "").Replace("\r", "").Split('\n'))
        {
            var m = TriageLine.Match(line);
            if (!m.Success)
            {
                keep.Add(line);
                continue;
            }
            var parts = m.Groups["rest"].Value.Split('|');
            if (parts.Length < 2 || !int.TryParse(parts[0].Trim().Trim('[', ']', '#', '`', '*'), out int id) || id <= 0) continue;
            string tag = TriageTagName(parts[1]);
            if (tag == null || list.Count >= MaxTriage || list.Any(x => x.Id == id)) continue;
            string note = parts.Length > 2 ? LineText(string.Join(" ", parts.Skip(2)), TriageNote) : "";
            list.Add(new TriageTag { Id = id, Tag = tag, Note = note });
        }
        clean = Tidy(string.Join("\n", keep));
        return list;
    }

    // ---- Talent plan ------------------------------------------------------------------

    // "@yetenek 10 Improved Aspect of the Hawk 1", "- @yetenek: 11 | Improved Aspect of the Hawk | 2",
    // "@yetenek 12 Endurance Training (Rank 1)"
    static readonly Regex TalentLine = new(@"^[ \t>*•`-]*@yetenek\b[ \t]*:?[ \t]*(?<rest>.*)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    static readonly Regex TalentParts = new(@"^(?<lv>\d{1,3})\s*[|:,.-]?\s*(?<name>.*?)\s*[|,:-]?\s*\(?(?:rank|rütbe|rutbe)?\s*(?<r>\d{1,2})\)?\s*\.?$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    public const int MaxTalentSteps = 51;

    // Talent plan lines are taken out of the answer (broken ones too). The addon checks every
    // name against the game's talents. Level 1-100, rank 1-9, a name; the first step for a level
    // wins; at most 51 (levels 10-60).
    public static List<TalentStep> ExtractTalentPlan(string text, out string clean)
    {
        var list = new List<TalentStep>();
        var keep = new List<string>();
        foreach (var line in (text ?? "").Replace("\r", "").Split('\n'))
        {
            var m = TalentLine.Match(line);
            if (!m.Success)
            {
                keep.Add(line);
                continue;
            }
            var p = TalentParts.Match(Regex.Replace(m.Groups["rest"].Value, @"[`*""“”]", "").Trim());
            if (!p.Success || !int.TryParse(p.Groups["lv"].Value, out int lv) || !int.TryParse(p.Groups["r"].Value, out int rank)) continue;
            string name = LineText(p.Groups["name"].Value, 60).Trim('\'', ' ', '.', ',', ':', '-');
            if (name == "" || lv is < 1 or > 100 || rank is < 1 or > 9 || list.Count >= MaxTalentSteps || list.Any(x => x.Level == lv)) continue;
            list.Add(new TalentStep { Level = lv, Name = name, Rank = rank });
        }
        clean = Tidy(string.Join("\n", keep));
        return list.OrderBy(x => x.Level).ToList();
    }

    // ---- Suggested replies ("cevap") -------------------------------------------------

    // "@yanit Sure, inv me | Tabii, davet et", "- @yanıt: `On my way!`"
    static readonly Regex ReplyLine = new(@"^[ \t>*•`-]*@yan[ıi]t\b[ \t]*:?[ \t]*(?<r>.*)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    // A WoW chat line is at most 255 bytes; the addon adds "/w Name " in front.
    public const int MaxReplies = 3, ReplyChars = 180, ReplyMeaning = 100;

    // Reply lines are taken out of the answer (extra ones too); what is left is the translation.
    // The English text is before the first |, the optional meaning after it. Quotes and format
    // marks are dropped, the same reply twice counts once.
    public static List<Reply> ExtractReplies(string text, out string clean)
    {
        var list = new List<Reply>();
        var keep = new List<string>();
        foreach (var line in (text ?? "").Replace("\r", "").Split('\n'))
        {
            var m = ReplyLine.Match(line);
            if (!m.Success)
            {
                keep.Add(line);
                continue;
            }
            var parts = m.Groups["r"].Value.Split('|', 2);
            string t = LineText(parts[0], 400).Trim('"', '“', '”', ' ');
            if (t.Length > ReplyChars) t = t[..ReplyChars].TrimEnd();
            string meaning = parts.Length > 1 ? LineText(parts[1], ReplyMeaning).Trim('"', '“', '”', '(', ')', ' ') : "";
            if (t != "" && list.Count < MaxReplies && !list.Any(x => string.Equals(x.Text, t, StringComparison.OrdinalIgnoreCase)))
                list.Add(new Reply { Text = t, Meaning = meaning == "" ? null : meaning });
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
    public void Publish(AppSettings cfg)
    {
        string wow = cfg.WowDir;
        if (!Paths.IsWowDir(wow)) throw new InvalidOperationException(Locale.T("oyun klasörü ayarlı değil", "the game folder is not set"));
        string source;
        lock (gate) source = InboxSource(answers, cfg);
        var bytes = new UTF8Encoding(false).GetBytes(source);
        int written = 0;
        for (int i = 1; i <= Paths.Slots; i++)
        {
            string dir = Paths.SlotDir(wow, i);
            if (!Directory.Exists(dir)) continue;
            FileUtil.WriteAtomic(Path.Combine(dir, "Inbox.lua"), bytes);
            written++;
        }
        if (written == 0) throw new InvalidOperationException(Locale.T("posta kutuları yok: uygulamada Addon'u kur", "no mailboxes: press Install addon in the app"));
    }

    public static string InboxSource(IEnumerable<StoredAnswer> list, AppSettings cfg)
    {
        var sb = new StringBuilder();
        sb.Append("-- WoW AI Bridge tarafından yazıldı. Elle değiştirme.\n");
        sb.Append("ClaudeChat_Inbox = {\n");
        sb.Append("  v = 1,\n");
        sb.Append("  updated = ").Append(DateTimeOffset.UtcNow.ToUnixTimeSeconds()).Append(",\n");
        sb.Append("  app = { model = ").Append(Lua(AppSettings.ModelLabel(cfg.Model))).Append(", web = ").Append(cfg.Web ? "true" : "false").Append(" },\n");
        sb.Append("  answers = {\n");
        foreach (var a in list)
        {
            sb.Append("    { id = ").Append(Lua(a.Id))
              .Append(", ok = ").Append(a.Ok ? "true" : "false")
              .Append(", text = ").Append(Lua(a.Text))
              .Append(", model = ").Append(Lua(a.Model ?? ""))
              .Append(", sec = ").Append(a.Seconds);
            if (a.Tok > 0)
                sb.Append(", tok = ").Append(a.Tok).Append(", lim = ").Append(a.Lim).Append(", cmp = ").Append(a.Cmp ? "true" : "false")
                  .Append(", sums = ").Append(a.Sums).Append(", sumFrom = ").Append(a.SumFrom).Append(", sumTo = ").Append(a.SumTo);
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
            if (a.Triage is { Count: > 0 })
            {
                // Quest log triage tags: quest ID, now / later / group / drop, short reason.
                sb.Append(", tri = { ");
                foreach (var t in a.Triage.Take(MaxTriage))
                    sb.Append("{ id = ").Append(t.Id).Append(", tag = ").Append(Lua(t.Tag))
                      .Append(", note = ").Append(Lua(cfg.Ascii ? ToAscii(t.Note ?? "") : t.Note ?? "")).Append(" }, ");
                sb.Append('}');
            }
            if (a.TalentPlan is { Count: > 0 })
            {
                // Talent plan: level, the talent's name as written (the addon matches it), rank.
                sb.Append(", tp = { ");
                foreach (var t in a.TalentPlan.Take(MaxTalentSteps))
                    sb.Append("{ lv = ").Append(t.Level).Append(", n = ").Append(Lua(t.Name)).Append(", r = ").Append(t.Rank).Append(" }, ");
                sb.Append('}');
            }
            if (a.Replies is { Count: > 0 })
            {
                // Suggested replies: the addon puts the English text into the chat box on a click.
                sb.Append(", rp = { ");
                foreach (var r in a.Replies.Take(MaxReplies))
                {
                    sb.Append("{ t = ").Append(Lua(cfg.Ascii ? ToAscii(r.Text) : r.Text));
                    if (!string.IsNullOrEmpty(r.Meaning)) sb.Append(", m = ").Append(Lua(cfg.Ascii ? ToAscii(r.Meaning) : r.Meaning));
                    sb.Append(" }, ");
                }
                sb.Append('}');
            }
            if (a.Follow is { Count: > 0 })
            {
                // Takip soruları: tıklanınca soru olarak gider, en fazla 3.
                sb.Append(", f = { ");
                foreach (var q in a.Follow.Take(MaxFollow))
                    sb.Append(Lua(cfg.Ascii ? ToAscii(q) : q)).Append(", ");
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
        if (index < 1 || index > Paths.Signals) return;
        string file = Paths.Signal(wow, index);
        if (File.Exists(file)) FileUtil.WriteAtomic(file, FileUtil.SilentWav());
    }

    void ResetSignals(string wow)
    {
        if (!Paths.IsWowDir(wow)) return;
        for (int i = 1; i <= Paths.Signals; i++)
        {
            string file = Paths.Signal(wow, i);
            if (File.Exists(file)) FileUtil.WriteAtomic(file, FileUtil.Empty);
        }
        log(Locale.T("Zil dosyaları sıfırlandı (500 cevap doldu).", "Signal files reset (500 answers reached)."));
    }

    // Uygulama açıkken beat1/beat2 sırayla çalar; oyun buna bakıp "uygulama hazır" der.
    readonly Dictionary<string, bool> reasonWritten = new();
    int beatTicks;

    void Beat()
    {
        try
        {
            string wow = config().WowDir;
            if (!Paths.IsWowDir(wow) || !File.Exists(Paths.StatusFile(wow, "st"))) return;
            if (++beatTicks % 20 == 0) reasonWritten.Clear(); // arada biri değiştirdiyse tazele
            foreach (var r in new[] { "need-login", "problem" })
            {
                bool on = r == Reason;
                if (!reasonWritten.TryGetValue(r, out var was) || was != on)
                {
                    FileUtil.WriteAtomic(Paths.StatusFile(wow, r), on ? FileUtil.SilentWav() : FileUtil.Empty);
                    reasonWritten[r] = on;
                }
            }
            int next = beat == 1 ? 2 : 1;
            // Eskisi önce susar, sonra yenisi çalar: hiçbir an ikisi birden çalmaz.
            FileUtil.WriteAtomic(Paths.StatusFile(wow, $"beat{beat}"), FileUtil.Empty);
            FileUtil.WriteAtomic(Paths.StatusFile(wow, $"beat{next}"), FileUtil.SilentWav());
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
            if (!Paths.IsWowDir(wow) || !File.Exists(Paths.StatusFile(wow, "st"))) return;
            foreach (var name in new[] { "beat1", "beat2", "need-login", "problem" })
                FileUtil.WriteAtomic(Paths.StatusFile(wow, name), FileUtil.Empty);
        }
        catch { }
    }

    public void RefreshBeat() => reasonWritten.Clear();

    // ---- Kalıcı cevaplar ----------------------------------------------------

    static List<StoredAnswer> LoadAnswers()
    {
        try
        {
            if (File.Exists(Paths.AnswersFile))
                return JsonSerializer.Deserialize<List<StoredAnswer>>(File.ReadAllText(Paths.AnswersFile)) ?? new();
        }
        catch { }
        return new();
    }

    void SaveAnswers()
    {
        Directory.CreateDirectory(Paths.DataDir);
        FileUtil.WriteAtomic(Paths.AnswersFile, JsonSerializer.Serialize(answers));
    }

    public void Dispose()
    {
        inboxTimer?.Dispose();
        beatTimer?.Dispose();
        queue.Writer.TryComplete();
        Silence();
    }
}

// Claude'a giden metinler, isteğin dilinde (Bridge.Request.Lang): Türkçe istekte Türkçe,
// İngilizce istekte baştan sona İngilizce (İngilizce oynayana giden isteme Türkçe karışmasın).
// Her kuralın bir Türkçesi, bir İngilizcesi var. Cevabın dili ayrıca her soruda söylenir
// (AnswerLanguage): kullanıcının kendi sistem istemi iki dilde de aynı gider.
// Satır işaretleri (@nokta, @adim, @hatirlat seviye/bolge/dakika, @makro ... @makro-son,
// @cubuk, @sor) iki dilde de aynı yazılır: ayrıştırıcılar (Bridge.Extract...) ve addon onları okur.
static class Prompts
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

    // DefaultSystem'in İngilizcesi: içerik ve kurallar aynı.
    public const string DefaultSystemEn =
@"You are an assistant who helps a player of World of Warcraft: Forever from inside the game. Your answer will be read in a small chat window in the game.

About WoW Forever: a separate version released by Blizzard on 4 November 2026, based on Classic (2004) but also adding new story and content. Most of the original 2004 content (zones, quests, NPCs) is the same. If you are not sure about new content specific to Forever, or about where a quest or NPC is, and web search is on, search (Wowhead, warcraft.wiki.gg). Do not make up things you are not sure of; say that you are not sure.

Every question comes with the GAME CONTEXT: the player's zone, coordinates, level, race, class, faction, target and quest log. Base your answer on it. Phrases like ""this quest"", ""around here"" and ""my target"" refer to this context.

Writing rules:
- Every question comes with an ANSWER LANGUAGE: write the answer in that language. Be short and clear.
- Do not use Markdown: no asterisks, hash signs, tables, code blocks or links. If you need a list, start each line with ""- "".
- When describing a place, give the zone name and coordinates (for example: Elwynn Forest 42, 65) and give the direction from the player's current coordinates (such as northeast, about 300 yards).
- Write quest, NPC, item and zone names as they appear in the game (usually English); if needed, add a short explanation in the answer language.
- Do not help with bots, automation, cheats or anything else that breaks Blizzard's rules.";

    public static string DefaultSystemFor(string lang) => Locale.IsEn(lang) ? DefaultSystemEn : DefaultSystem;

    // Her soruda giden cevap dili satırı. Kullanıcının kendi sistem istemi "Türkçe yaz"
    // diyebilir; bu satır onu geçer. labels: zindan kartı, satır etiketleri olduğu gibi kalır.
    public static string AnswerLanguage(string lang, bool labels = false)
    {
        if (Locale.IsEn(lang))
            return labels
                ? "ANSWER LANGUAGE: English. Write the whole card in English and keep the line labels exactly as given (even if the system prompt is in another language)."
                : "ANSWER LANGUAGE: English. Write the whole answer in English (even if the system prompt or the earlier conversation is in another language).";
        return labels
            ? "CEVAP DİLİ: Türkçe. Satır başındaki etiketler dışında her şeyi Türkçe yaz (sistem isteminde başka bir dil yazsa bile)."
            : "CEVAP DİLİ: Türkçe. Cevabın tamamını Türkçe yaz (sistem isteminde ya da önceki konuşmada başka bir dil olsa bile).";
    }

    // Kullanıcının kendi sistem istemi (dosya) iki dilde de gider; yoksa isteğin dilindeki
    // varsayılan. Dosya iki varsayılandan birinin aynısıysa (düzenleyicide değiştirmeden
    // Kaydet'e basılmış) kullanıcı istemi sayılmaz: yoksa İngilizce istek Türkçe varsayılanı alırdı.
    public static string System(string lang)
    {
        try
        {
            if (File.Exists(Paths.SystemPromptFile))
            {
                string text = File.ReadAllText(Paths.SystemPromptFile, Encoding.UTF8);
                if (!string.IsNullOrWhiteSpace(text) && !IsDefault(text)) return text;
            }
        }
        catch { }
        return DefaultSystemFor(lang);
    }

    static bool IsDefault(string text)
    {
        static string Norm(string s) => s.Replace("\r\n", "\n").Trim();
        string t = Norm(text);
        return t == Norm(DefaultSystem) || t == Norm(DefaultSystemEn);
    }

    // withHistory = false: oturumdan devam ediliyor, önceki konuşma Claude'da zaten var.
    public static string Prompt(Bridge.Request req, AppSettings cfg, bool withHistory = true, List<Bridge.Turn> missed = null)
    {
        string T(string tr, string en) => Locale.T(req.Lang, tr, en);
        var sb = new StringBuilder();
        if (withHistory && req.History is { Count: > 0 })
        {
            sb.AppendLine(T("Önceki konuşma (eskiden yeniye):", "Earlier conversation (oldest first):"));
            foreach (var t in req.History)
                sb.Append(t.Role == "claude" ? T("Sen: ", "You: ") : T("Oyuncu: ", "Player: ")).AppendLine(t.Text);
            sb.AppendLine();
        }
        else if (!withHistory && missed is { Count: > 0 })
        {
            // Oturum sürüyor ama hafıza bir süre kapalıydı: o aradaki konuşma oturumda yok.
            sb.AppendLine(T("Hafıza kapalıyken bu sohbette konuşulanlar (bu oturumda yok, eskiden yeniye):",
                "Said in this chat while memory was off (not in this session yet, oldest first):"));
            foreach (var t in missed)
                sb.Append(t.Role == "claude" ? T("Sen: ", "You: ") : T("Oyuncu: ", "Player: ")).AppendLine(t.Text);
            sb.AppendLine();
        }
        sb.AppendLine(T("OYUN BAĞLAMI (addon'un şu an okuduğu bilgiler):", "GAME CONTEXT (what the addon reads right now):"));
        sb.AppendLine(string.IsNullOrWhiteSpace(req.Context) ? T("bilinmiyor", "unknown") : req.Context);
        sb.AppendLine();
        if (!string.IsNullOrWhiteSpace(req.Death))
        {
            sb.AppendLine(T("ÖLÜM KAYDI (addon'un oyuncunun son ölümünden kaydettikleri; nedeni buna bakarak açıkla):",
                "DEATH LOG (what the addon recorded about the player's last death; explain the cause from it):"));
            sb.AppendLine(req.Death);
            sb.AppendLine();
        }
        sb.Append(T("CEVAP UZUNLUĞU: ", "ANSWER LENGTH: ")).AppendLine(cfg.Length switch
        {
            "kisa" => T("En fazla 2-3 kısa satır.", "At most 2-3 short lines."),
            "detayli" => T("Gerekirse 10-15 satıra kadar ayrıntılı anlat.", "If needed, explain in detail, up to 10-15 lines."),
            _ => T("Genelde 3-6 satır.", "Usually 3-6 lines."),
        });
        if (!cfg.Web) sb.AppendLine(T("Web araması kapalı: yalnız bildiklerinle cevap ver.", "Web search is off: answer only from what you know."));
        if (req.ShotState == "var")
            sb.AppendLine(T("EKRAN GÖRÜNTÜSÜ: Oyuncu bu soruyla oyun ekranının bir görüntüsünü ekledi (bu mesajdaki resim). Cevaplarken ona bak: ekrandaki pencereleri, yazıları, eşya/yetenek bilgilerini, haritayı ve hedefi kullan. Claude sohbet penceresi görüntü alınırken gizlendi.",
                "SCREENSHOT: With this question the player attached a screenshot of the game screen (the image in this message). Look at it when you answer: use the windows, text, item/spell info, map and target on the screen. The addon's chat window was hidden while the screenshot was taken."));
        else if (req.ShotState == "yok")
            sb.AppendLine(T("EKRAN GÖRÜNTÜSÜ: Oyuncu bir ekran görüntüsü eklemek istedi ama görüntü alınamadı. Cevabının başında bunu tek kısa cümleyle söyle, sonra bağlama göre cevap ver.",
                "SCREENSHOT: The player wanted to attach a screenshot, but it could not be taken. Say so in one short sentence at the start of your answer, then answer from the context."));
        sb.AppendLine();
        sb.Append(T("OYUNCUNUN SORUSU: ", "PLAYER'S QUESTION: ")).AppendLine(req.Question);
        sb.AppendLine(AnswerLanguage(req.Lang)); // sorunun hemen altında: gözden kaçmasın
        sb.AppendLine(T(ToneRule, ToneRuleEn)); // her soruda: süren (hafızalı) oturumlara da gider
        sb.AppendLine();
        sb.AppendLine(req.Guide ? T(GuideRule, GuideRuleEn) : T(PointsRule, PointsRuleEn));
        sb.AppendLine();
        sb.AppendLine(T(RemindRule, RemindRuleEn));
        sb.AppendLine();
        sb.AppendLine(T(MacroRule, MacroRuleEn));
        sb.AppendLine();
        sb.AppendLine(T(BarRule, BarRuleEn));
        if (HasTrainerList(req.Context))
        {
            sb.AppendLine();
            sb.AppendLine(T(TrainerRule, TrainerRuleEn));
        }
        if (HasTravelLine(req.Context))
        {
            sb.AppendLine();
            sb.AppendLine(T(TravelRule, TravelRuleEn));
        }
        if (HasQuestTags(req.Context))
        {
            sb.AppendLine();
            sb.AppendLine(T(QuestTagRule, QuestTagRuleEn));
        }
        if (req.Triage)
        {
            sb.AppendLine();
            sb.AppendLine(T(TriageRule, TriageRuleEn));
        }
        if (WantsTalentPlan(req.Question))
        {
            sb.AppendLine();
            sb.AppendLine(T(TalentPlanRule, TalentPlanRuleEn));
        }
        // Rehber modunda adımlar yeter; oyunda "Takip soruları" kapalıysa (nf) da gitmez.
        if (!req.Guide && !req.NoFollow)
        {
            sb.AppendLine();
            sb.AppendLine(T(FollowRule, FollowRuleEn));
        }
        return sb.ToString();
    }

    // Tone (user, 2026-12-04: "bana emir verme", "kapat yeter gibi konuşuyor"): advise, do not
    // decide for the player when to stop shopping, save money or move on.
    const string ToneRule =
@"ÜSLUP: Oyuncuya emir verme, kararı ona bırak. Seçenekleri ve artısını eksisini söyle, önerini ""bence"" diye ver; ""al"", ""bitir"", ""kapat"", ""bu kadar yeter"", ""parayı tut"" gibi buyurma. Bir işi (alışveriş, arama, görev) ne zaman bırakacağına, parasını nasıl harcayacağına ya da sonra ne yapacağına oyuncu karar verir: o sormadıkça işi kapatmayı ya da başka işe geçmeyi önerme. Oyuncu devam etmek isterse istediğine bakmayı sürdür.";
    const string ToneRuleEn =
@"TONE: Do not give the player orders; leave the decision to them. Give the options with their pros and cons and offer your view as advice (""I would...""), not commands like ""buy"", ""finish"", ""stop here"", ""that's enough"", ""save your money"". The player decides when to stop something (shopping, searching, a quest), how to spend their money and what to do next: unless they ask, do not suggest wrapping up or moving on to something else. If the player wants to keep going, keep looking at what they ask for.";

    // The talent plan rule goes only with questions about talents (also the talent watcher's
    // question "N unspent talent points..."), not with every question.
    public static bool WantsTalentPlan(string question)
    {
        string q = (question ?? "").ToLowerInvariant();
        return q.Contains("yetenek") || q.Contains("talent") || q.Contains("build") || q.Contains("spec");
    }

    // Talent plan: Bridge.ExtractTalentPlan -> mailbox "tp" -> the addon (Feat.TalentPlan).
    const string TalentPlanRule =
@"YETENEK PLANI (yalnız oyuncu yetenek puanlarını nasıl dağıtacağını sorarsa ya da bir yetenek planı/build isterse; oyuncu bu satırları görmez, addon planı kaydeder ve her puanda sıradakini söyler):
Cevabın en sonuna plandaki her yetenek puanı için seviye sırasıyla bir satır ekle:
@yetenek <seviye> <yeteneğin oyundaki adı> <o puandan sonraki rütbesi>
Örnek: @yetenek 11 Improved Aspect of the Hawk 2
- Yetenek puanı 10. seviyede başlar, her seviyede bir puan: 10'dan 60'a kadar en fazla 51 satır; oyuncu başka bir seviyeye kadar isterse oraya kadar.
- Adı oyunun yetenek ağacındaki gibi yaz (OYUN BAĞLAMI'ndaki istemci dilinde); rütbe o yeteneğin o seviyedeki toplam rütbesi (aynı yeteneğe ikinci puan: 2).
- Oyuncunun şimdiye kadar verdiği puanları (OYUN BAĞLAMI'ndaki Yetenekler satırı) planın başında koru.
- Yetenekler satırında ""alınan yetenekler"" varsa (kademeli sistem: her kademede bir seçim), seviye o kademenin açıldığı seviye ve rütbe 1 olsun; her kademe için bir satır.
- Normal metinde planı kısaca özetle (hangi ağaç, neden, önemli seviyeler); satırları metinde tekrar sayma.
- Anahtar kelime @yetenek her dilde aynen kalır. Plan istenmediyse hiç ekleme.";

    const string TalentPlanRuleEn =
@"TALENT PLAN (only if the player asks how to spend talent points or asks for a talent plan / build; the player does not see these lines, the addon saves the plan and names the next talent at every point):
Add one line per talent point of the plan at the very end of your answer, in level order:
@yetenek <level> <the talent's name as in the game> <its rank after that point>
Example: @yetenek 11 Improved Aspect of the Hawk 2
- Talent points start at level 10, one per level: at most 51 lines from 10 to 60; up to another level if the player asks for that.
- Write the name as in the game's talent tree (in the client language from the GAME CONTEXT); the rank is the talent's total rank at that level (a second point in the same talent: 2).
- Keep the points the player has already spent (the Talents line in the GAME CONTEXT) at the start of the plan.
- If the Talents line lists ""talents taken"" (a tiered system: one choice per tier), use the level at which that tier opens and rank 1; one line per tier.
- Sum up the plan briefly in the normal text (which tree, why, key levels); do not list the lines again in the text.
- Write the keyword @yetenek exactly like this in every language. If no plan was asked for, add none.";

    // Takip soruları: oyunda cevabın altında tek tıkla sorulan bağlantılar (Bridge.ExtractFollow).
    const string FollowRule =
@"TAKİP SORULARI (yalnız bu cevaptan sonra oyuncunun gerçekten sorması en yararlı olacak bir sonraki soru varsa; oyuncu bu satırları metin olarak görmez, addon her birini cevabın altında tek tıkla sorulan bir bağlantı yapar):
@sor <kısa soru>
Örnek (pet besleme cevabının altında):
@sor Hangi yiyecekleri sever?
@sor Mutluluğunu nasıl görürüm?
- En fazla 3 satır, cevabın en sonunda. Her biri 60 harften kısa tek bir soru; oyuncunun ağzından, cevap dilinde.
- Genel ya da cevabın zaten söylediğini soran satır yazma (""Başka bir şey var mı?"", ""Daha fazla anlat""). Doğal bir sonraki soru yoksa @sor hiç yazma.";

    const string FollowRuleEn =
@"FOLLOW-UP QUESTIONS (only if there is a next question that would genuinely be the most useful thing for the player to ask after this answer; the player does not see these lines as text, the addon turns each one into a link under the answer that asks it with one click):
@sor <short question>
Example (under an answer about feeding the pet):
@sor What food does it like?
@sor How do I see its happiness?
- Write @sor exactly like this (a fixed keyword, do not translate it).
- At most 3 lines, at the very end of the answer. Each one a single question under 60 characters, written as the player would ask it, in the answer language.
- Do not write generic lines or ones the answer already covers (""Anything else?"", ""Tell me more""). If there is no natural next question, write no @sor at all.";

    // Eğitmen ya da Beast Training penceresi açıkken addon listesini bağlama koyar
    // (ClaudeChat.lua Feat.trainerText / Feat.beastText başlıkları, iki dilde).
    public static bool HasTrainerList(string context) => !string.IsNullOrEmpty(context)
        && (context.Contains("Eğitmen listesi (") || context.Contains("Pet eğitim listesi (")
            || context.Contains("Trainer list (") || context.Contains("Pet training list ("));

    const string TrainerRule =
@"EĞİTMEN: OYUN BAĞLAMI'nda Eğitmen listesi ya da Pet eğitim listesi varsa yalnız o listeden öner: önce parasının (pet için boş eğitim puanının) yettiği ve sınıfına, seviyesine en çok yarayanlar, sonra yetmeyenler ve bekleyebilecekler; satın almayı oyuncu kendisi yapar.";

    const string TrainerRuleEn =
@"TRAINER: If the GAME CONTEXT has a Trainer list or a Pet training list, recommend only from that list: first what the player can afford (for the pet: its free training points) and what helps their class and level most, then what they cannot afford yet and what can wait; the player buys it themselves.";

    // Ayrıntılı bilgi açıkken addon ocak yerini, ocak taşını ve bilinen uçuş noktalarını bağlama
    // koyar (ClaudeChat.lua Feat.travelText; satır başı iki dilde). Başlık değişirse ikisi birlikte.
    public static bool HasTravelLine(string context) => !string.IsNullOrEmpty(context)
        && (context.Contains("Ulaşım: ") || context.Contains("Travel: "));

    const string TravelRule =
@"ULAŞIM: OYUN BAĞLAMI'nda Ulaşım satırı varsa yol tarif ederken onu kullan. Ocak taşı hazırsa ve ocak yeri hedefe yakınsa ocağı öner; hazır değilse kalan süreyi söyle. Uçuşu yalnız bilinen uçuş noktaları arasında öner; listede olmayan bir noktaya uçmayı önerme, oraya yürüyerek gidip uçuş ustasıyla konuşması gerektiğini söyle. Liste son açılan uçuş haritasından: uçuş haritası henüz açılmadıysa bilinen noktaları bilmediğini söyle, uydurma.";

    const string TravelRuleEn =
@"TRAVEL: If the GAME CONTEXT has a Travel line, use it when giving directions. If the Hearthstone is ready and the hearth is close to the destination, suggest hearthing; if it is not ready, say how long is left. Suggest flying only between known flight points; never suggest flying to a point that is not on the list, say the player has to walk there and talk to the flight master first. The list comes from the last flight map the player opened: if the flight map has not been opened yet, say you do not know the known points; do not make them up.";

    // The addon writes this legend in front of its quest log line when a quest has a group size,
    // elite tag or difficulty color (ClaudeChat.lua questText; both languages). Change together.
    public static bool HasQuestTags(string context) => !string.IsNullOrEmpty(context)
        && (context.Contains("Görev defteri (etiketler:") || context.Contains("Quest log (tags:"));

    const string QuestTagRule =
@"GÖREV ETİKETLERİ: Görev defterindeki [grup N] önerilen kişi sayısıdır, [elit] elit görevdir, renk oyunun oyuncuya göre zorluk rengidir (gri: çok kolay, deneyimi az; yeşil, sarı: uygun; turuncu: zor; kırmızı: çok zor). Oyuncuyu tek başına [elit] ya da [grup N] görevine, turuncu ya da kırmızı göreve gönderme; grup bulmasını, önce seviye atlamasını ya da sonraya bırakmasını öner. Gri görevleri öne koyma.";

    const string QuestTagRuleEn =
@"QUEST TAGS: In the quest log, [group N] is the suggested group size, [elite] is an elite quest and the color is the game's difficulty color for the player (gray: trivial, little experience; green, yellow: fine; orange: hard; red: very hard). Do not send the player alone to an [elite] or [group N] quest, or to an orange or red one; suggest finding a group, leveling up first or leaving it for later. Do not put gray quests first.";

    // Only when the player asked to sort the quest log (request field "tri"): one @gorev line per
    // quest, Bridge.ExtractTriage. The keyword and the four tag words stay the same in every language.
    const string TriageRule =
@"GÖREV DEFTERİ AYIKLAMA (oyuncu defterini ayıklamanı istedi; oyuncu bu satırları metin olarak görmez, addon her görevin etiketini görev menüsünde, rehberde ve bağlamda renkli gösterir):
OYUN BAĞLAMI'ndaki Görev defteri satırında (id N) yazan her görev için cevabın en sonuna bir satır ekle:
@gorev <görev id> | <simdi, sonra, grup ya da birak> | <cevap dilinde kısa neden, en fazla 60 harf>
Örnek: @gorev 4812 | grup | Elit, 3 kişiyle git
- simdi: seviyesine uygun ve yapılabilir; sonra: şimdilik zor (turuncu, kırmızı) ya da yolu uzak; grup: [grup N] ya da [elit] ve tek başına zor; birak: gri ve değmez, çok zor ya da gereksiz yere yer tutuyor.
- Görev id'sini bağlamdan aynen al; id'si olmayan göreve @gorev yazma. @gorev, simdi, sonra, grup ve birak kelimeleri her dilde aynen kalır.
- Cevabında kısa bir özet yaz: önce yapılacaklar, bırakılması önerilenler ve nedeni. Görevi bırakmayı oyuncu kendisi yapar.";

    const string TriageRuleEn =
@"QUEST LOG TRIAGE (the player asked you to sort their quest log; the player does not see these lines as text, the addon shows each quest's tag in color in its quest menu, its guide and the context):
For every quest in the Quest log line of the GAME CONTEXT that has an (id N), add one line at the very end of your answer:
@gorev <quest id> | <simdi, sonra, grup or birak> | <short reason in the answer language, at most 60 characters>
Example: @gorev 4812 | grup | Elite, go with 3 people
- simdi (now): fits the player's level and can be done; sonra (later): too hard for now (orange, red) or far away; grup (group): [group N] or [elite] and hard alone; birak (drop): gray and not worth it, far too hard, or taking a slot for nothing.
- Take the quest id exactly from the context; write no @gorev for a quest without an id. Write @gorev and the words simdi, sonra, grup and birak exactly like this in every language (fixed keywords, do not translate them).
- In your answer write a short summary: what to do first, which ones to drop and why. The player abandons quests themselves.";

    // Her soruda: yetenek dizilimi önerilirse oyunda tek tıkla eylem çubuğuna dizilir.
    const string BarRule =
@"EYLEM ÇUBUĞU (yalnız oyuncuya bir yetenek dizilimi, rotasyon ya da ""1'e şunu, 2'ye bunu koy"" türü bir tuş düzeni önerirsen; oyuncu bu satırları görmez, addon tek tıkla bu yetenekleri ana eylem çubuğundaki tuşlara yerleştirir ve eski düzeni yedekler):
@cubuk <tuş, 1-12> <büyü, eşya ya da makro adı>
Örnek:
@cubuk 1 Charge
@cubuk 2 Heroic Strike
- Yalnız oyuncunun bildiği büyüleri yaz: OYUN BAĞLAMI'nda Yetenek kitabı satırı varsa yalnız oradakileri, yoksa bu seviyede ve sınıfta bilinenleri. Adları OYUN BAĞLAMI'ndaki istemci diline göre, oyunda göründüğü gibi yaz (enUS ise İngilizce); rütbe ya da açıklama ekleme.
- Bu cevapta @makro ile yazdığın bir makronun adını da bir tuşa koyabilirsin.
- Dizilimi cevabında kısaca metin olarak da anlat (hangi tuş ne zaman). En fazla 12 satır; oyuncu istemedikçe ve dizilim önermedikçe @cubuk yazma.";

    const string BarRuleEn =
@"ACTION BAR (only if you suggest an ability layout, a rotation or a key layout like ""put this on 1, that on 2"" to the player; the player does not see these lines, the addon places these abilities on the keys of the main action bar with one click and backs up the old layout):
@cubuk <key, 1-12> <spell, item or macro name>
Example:
@cubuk 1 Charge
@cubuk 2 Heroic Strike
- Write @cubuk exactly like this (a fixed keyword, do not translate it).
- Only list spells the player knows: if the GAME CONTEXT has a Spellbook line, only the ones in it, otherwise the ones known at this level and class. Write the names in the client language given in the GAME CONTEXT, as they appear in the game (English for enUS); do not add ranks or descriptions.
- You can also put the name of a macro you wrote with @makro in this answer on a key.
- Also describe the layout briefly in the text of your answer (which key when). At most 12 lines; do not write @cubuk unless the player asks for a layout or you suggest one.";

    // Her soruda: makro istenirse oyunda tek tıkla oluşturulur.
    const string MacroRule =
@"MAKRO (yalnız oyuncu makro isterse ya da önerdiğin şey bir makroyla çok daha kolay olacaksa; oyuncu bu satırları metin olarak görmez, addon makroyu tek tıkla oluşturur ve satırlarını gösterir):
@makro <kısa ad, en fazla 16 harf>
#showtooltip
/cast <büyü adı>
@makro-son
- Makro en fazla 255 karakter. Komutlar İngilizce: /cast, /use, /target, /startattack, /castsequence, #showtooltip; koşullar [mod:shift], [@mouseover,harm] gibi.
- Büyü, eşya ve NPC adlarını OYUN BAĞLAMI'ndaki istemci diline göre yaz (enUS ise İngilizce adlar).
- OYUN BAĞLAMI'nda Pet satırı varsa beslemeyle ilgili önerin pet'in yediği yemek türlerine uysun. Oyuncu pet'ini nasıl besleyeceğini sorarsa /cast Feed Pet ve /use <Pet satırındaki çanta yiyeceklerinden pet'in yiyebileceği biri> satırlı bir @makro yazıp @cubuk ile bir tuşa koyabilirsin; uygun yiyecek yoksa makro yazma, nereden bulacağını söyle.
- Cevabında makronun ne yaptığını kısaca anlat, makro satırlarını metinde ayrıca tekrarlama. En fazla 3 makro.";

    const string MacroRuleEn =
@"MACRO (only if the player asks for a macro or what you suggest would be much easier with a macro; the player does not see these lines as text, the addon creates the macro with one click and shows its lines):
@makro <short name, at most 16 characters>
#showtooltip
/cast <spell name>
@makro-son
- Write @makro and @makro-son exactly like this (fixed keywords, do not translate them).
- A macro is at most 255 characters. The commands are in English: /cast, /use, /target, /startattack, /castsequence, #showtooltip; conditions like [mod:shift], [@mouseover,harm].
- Write spell, item and NPC names in the client language given in the GAME CONTEXT (English names for enUS).
- If the GAME CONTEXT has a Pet line, feeding advice must match the pet's diet. If the player asks how to feed their pet, you may write a @makro with the lines /cast Feed Pet and /use <one of the bag foods in the Pet line that the pet can eat> and put it on a key with @cubuk; if there is no fitting food, write no macro and say where to get some.
- In your answer briefly explain what the macro does; do not repeat the macro lines in the text. At most 3 macros.";

    // Zindan kartı: oyunda ekranın kenarındaki küçük kart; satır başındaki etiketler renklenir.
    public static string Dungeon(Bridge.Request req)
    {
        string T(string tr, string en) => Locale.T(req.Lang, tr, en);
        var sb = new StringBuilder();
        sb.AppendLine(T("OYUN BAĞLAMI (addon'un şu an okuduğu bilgiler):", "GAME CONTEXT (what the addon reads right now):"));
        sb.AppendLine(string.IsNullOrWhiteSpace(req.Context) ? T("bilinmiyor", "unknown") : req.Context);
        sb.AppendLine();
        sb.Append(T("ZİNDAN: ", "DUNGEON: ")).AppendLine(req.Question);
        sb.AppendLine(AnswerLanguage(req.Lang, labels: true));
        sb.AppendLine();
        sb.AppendLine(T(DungeonRule, DungeonRuleEn));
        return sb.ToString();
    }

    // Etiketler addon'un ayrıştırdığı anahtarlar: Türkçe kartta Türkçe (addon İngilizce arayüzde
    // gösterirken çevirir), İngilizce kartta İngilizce (addon ikisini de tanır).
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

    const string DungeonRuleEn =
@"Prepare a short DUNGEON CARD for this dungeon that will stay at the edge of the screen in the game. Write only the card: no preface, title or closing sentence. Every line starts with one of the labels below; at most 16 lines, each one a single short line (under 110 characters).
Write the labels (Summary:, Boss:, Watch out:, Loot:, Quest:, Tip:) exactly as they are written here; write the rest of the line in the answer language:
Summary: <level range, number of bosses, average run time, where the entrance is>
Boss: <boss name> - <one-line tactic>   (one line for each important boss, in encounter order)
Watch out: <traps, dangerous packs, things to avoid>
Loot: <valuable item for the player's class> (<which boss>)
Quest: <quest related to this dungeon> - <what to do; where to get it if it is not in the player's quest log>
Tip: <short advice for the player's class, level and group>
- No Markdown. Write boss, item and quest names as they appear in the game (usually English).
- Do not write information you are not sure of. If you do not know the dungeon, write a single line: Summary: <what you know or do not know>.
- Do not add @nokta, @adim, @hatirlat, @makro or @cubuk lines.";

    // Rehber modu: adımlar oyunda ekranın kenarında liste olur.
    const string GuideRule =
@"REHBER MODU (oyuncu adım adım plan istedi; oyuncu bu satırları görmez, addon onları ekranın kenarında adım listesine çevirir):
Planı cevabında birkaç satırla anlat, sonra cevabın en sonuna yapılış sırasıyla her adım için bir satır ekle (en fazla 10):
@adim <cevap dilinde kısa adım, en fazla 80 harf> | <bölge adı> | <x> | <y> | <ilgili görevin adı>
Örnek (Türkçe cevapta): @adim Marshal Dughan'dan Wolves Across the Border'ı al | Elwynn Forest | 42.1 | 65.9 | Wolves Across the Border
- Yeri belli olmayan adımda bölge, x ve y boş kalsın: @adim Hearthstone'u Goldshire'a bağla | | | |
- Adım metnini cevap dilinde yaz (örnekler Türkçe cevap içindir); @adim kelimesi her dilde aynen kalır.
- Görev adını oyunda göründüğü gibi yaz; adım bir görevle ilgili değilse boş bırak.
- OYUN BAĞLAMI'nda Yetenek kitabı satırı varsa planı oyuncunun bildiği büyülere göre kur; seviyesine göre eğitmende öğrenebileceği yeni büyü ya da rütbe varsa uygun yere bir eğitmen adımı koy.
- Rehber modunda @nokta satırı ekleme: yerler adımlarda.";

    const string GuideRuleEn =
@"GUIDE MODE (the player asked for a step-by-step plan; the player does not see these lines, the addon turns them into a step list at the edge of the screen):
Describe the plan in a few lines in your answer, then at the very end of your answer add one line per step, in the order they are done (at most 10):
@adim <short step in the answer language, at most 80 characters> | <zone name> | <x> | <y> | <name of the related quest>
Example: @adim Pick up Wolves Across the Border from Marshal Dughan | Elwynn Forest | 42.1 | 65.9 | Wolves Across the Border
- For a step without a set place, leave zone, x and y empty: @adim Set your Hearthstone to Goldshire | | | |
- Write the step text in the answer language; write the word @adim exactly like this in every language (a fixed keyword, do not translate it).
- Write the quest name as it appears in the game; leave it empty if the step is not about a quest.
- If the GAME CONTEXT has a Spellbook line, build the plan around the spells the player knows; if for their level there are new spells or ranks to learn at the trainer, put a trainer step at a fitting place.
- Do not add @nokta lines in guide mode: the places are in the steps.";

    // Her soruda: oyuncu isterse hatırlatma kurulur.
    const string RemindRule =
@"HATIRLATMA (yalnız oyuncu açıkça bir şeyi hatırlatmanı isterse; oyuncu bu satırı görmez):
Cevabın en sonuna şu satırlardan birini ekle, addon zamanı gelince hatırlatır:
@hatirlat seviye <N> | <cevap dilinde kısa hatırlatma metni>
@hatirlat bolge <oyundaki bölge adı> | <cevap dilinde kısa hatırlatma metni>
@hatirlat dakika <N> | <cevap dilinde kısa hatırlatma metni>
@hatirlat para <miktar> | <cevap dilinde kısa hedef adı>
(para = karakterin parası bu miktara ulaşınca; miktar 90a, 1a 50g, 75g gibi: a altın, g gümüş, b bakır. Addon ilerlemeyi gösterir: ""Binek: 12a 40g / 90a, %14"". Hedef adı 1-3 kelime olsun, ör. Binek.)
@hatirlat, seviye, bolge, dakika ve para kelimeleri her dilde aynen kalır.
Cevabında hatırlatmayı kurduğunu tek cümleyle söyle. İstenmediyse hiç ekleme.";

    // Anahtar kelimeler (seviye, bolge, dakika) ayrıştırıcının okuduğu biçimde, Türkçe kalır.
    const string RemindRuleEn =
@"REMINDER (only if the player clearly asks you to remind them of something; the player does not see this line):
Add one of these lines at the very end of your answer, the addon reminds the player when the time comes:
@hatirlat seviye <N> | <short reminder text in the answer language>
@hatirlat bolge <zone name as in the game> | <short reminder text in the answer language>
@hatirlat dakika <N> | <short reminder text in the answer language>
@hatirlat para <amount> | <short goal name in the answer language>
(seviye = when the player reaches level N, bolge = when the player enters that zone, dakika = in N minutes, para = when the character's money reaches the amount; the amount like 90g, 1g 50s, 75s: g gold, s silver, c copper. The addon shows the progress: ""Mount: 12g 40s / 90g, 14%"". Keep the goal name to 1-3 words, e.g. Mount.)
Write @hatirlat and the keywords seviye, bolge, dakika and para exactly like this in every language; do not translate them.
In your answer say in one sentence that you set the reminder. If it was not asked for, do not add any.";

    // Çeviri: oyun sohbetine uygun, kısa ve tek satır.
    public const string TranslateSystem =
@"Sen World of Warcraft oyuncuları için oyun içi sohbet mesajlarını çeviren bir çevirmensin.
Yalnız çeviriyi yazarsın: tek satır, tırnak yok, açıklama ya da önsöz yok.
Oyun terimlerini ve kısaltmalarını (LF, LFG, LFM, WTS, WTB, inc, oom, brb, afk, ty, np, gz, CC, DPS, tank, heal, pull, wipe, ninja gibi) bilirsin.";

    public const string TranslateSystemEn =
@"You are a translator who translates in-game chat messages for World of Warcraft players.
You write only the translation: one line, no quotes, no explanation or preface.
You know the game terms and abbreviations (such as LF, LFG, LFM, WTS, WTB, inc, oom, brb, afk, ty, np, gz, CC, DPS, tank, heal, pull, wipe, ninja).";

    public static string TranslateSystemFor(string lang) => Locale.IsEn(lang) ? TranslateSystemEn : TranslateSystem;

    // "tren": oyuncunun yazdığını İngilizce sohbete (kaynak dil Türkçe olmayabilir).
    // "tr": gelen sohbet mesajını oyuncunun diline (req.Lang: Türkçe ya da İngilizce).
    // İstemin kendisi de req.Lang dilinde.
    public static string Translate(Bridge.Request req)
    {
        bool en = Locale.IsEn(req.Lang);
        if (req.Kind == "tren")
            return en
                ? "Translate the following text (whatever language it is written in) into the natural, short English that WoW players write in chat; use common game abbreviations where they fit. If the text is already in English, tidy it up for chat and write it.\n\nTEXT: " + req.Question
                : "Şu metni (hangi dilde yazılmış olursa olsun) WoW oyuncularının sohbette yazdığı doğal ve kısa İngilizceye çevir; yerindeyse yaygın oyun kısaltmalarını kullan. Metin zaten İngilizceyse sohbete uygun biçimde düzeltip yaz.\n\nMETİN: " + req.Question;
        string who = string.IsNullOrWhiteSpace(req.From) ? null : req.From.Trim();
        if (en)
            return $"Translate the following in-game chat message into English{(who == null ? "" : $" (from: {who})")}. Write abbreviations so that they are clear in English, and expand them very briefly in parentheses if needed. If the message is already in English, briefly write what it means.\n\nMESSAGE: " + req.Question;
        string from = who == null ? "" : $" (yazan: {who})";
        return $"Şu oyun içi sohbet mesajını Türkçeye çevir{from}. Kısaltmaları Türkçede anlaşılır yaz, gerekirse parantez içinde çok kısa aç. Mesaj zaten Türkçeyse anlamını kısaca yaz.\n\nMESAJ: " + req.Question;
    }

    // "cevap": translate an incoming chat message and suggest replies the player can send.
    public const string ReplySystem =
@"Sen World of Warcraft oyuncularına oyun içi sohbette yardım eden bir çevirmensin.
Gelen mesajı çevirir ve oyuncunun gönderebileceği kısa İngilizce cevaplar önerirsin. Yalnız istenen biçimde yazarsın: önsöz, açıklama, tırnak yok.
Oyun terimlerini ve kısaltmalarını (LF, LFG, LFM, WTS, WTB, inc, oom, brb, afk, ty, np, gz, CC, DPS, tank, heal, pull, wipe, ninja gibi) bilirsin.";

    public const string ReplySystemEn =
@"You are a translator who helps World of Warcraft players in in-game chat.
You translate an incoming message and suggest short English replies the player can send. You write only the requested format: no preface, explanation or quotes.
You know the game terms and abbreviations (such as LF, LFG, LFM, WTS, WTB, inc, oom, brb, afk, ty, np, gz, CC, DPS, tank, heal, pull, wipe, ninja).";

    public static string ReplySystemFor(string lang) => Locale.IsEn(lang) ? ReplySystemEn : ReplySystem;

    // Channel names the addon sends in "ch".
    static string ChannelName(string ch, bool en) => (ch ?? "").ToLowerInvariant() switch
    {
        "whisper" => en ? "whisper" : "fısıltı",
        "party" => en ? "party" : "grup",
        "raid" => "raid",
        "instance" => en ? "instance group" : "zindan grubu",
        "guild" => "guild",
        "officer" => en ? "guild officers" : "guild subayları",
        "say" => en ? "say (nearby)" : "yakındakiler (say)",
        "yell" => en ? "yell" : "bağırma (yell)",
        "channel" => en ? "public channel (the reply goes as a whisper)" : "genel kanal (cevap fısıltıyla gider)",
        _ => en ? "chat" : "sohbet",
    };

    // First line: the translation into the player's language; then at most 3 "@yanit" lines.
    // The keyword is the same in both languages (Bridge.ExtractReplies).
    public static string Reply(Bridge.Request req)
    {
        bool en = Locale.IsEn(req.Lang);
        string who = string.IsNullOrWhiteSpace(req.From) ? null : req.From.Trim();
        string me = string.IsNullOrWhiteSpace(req.Context) ? null : req.Context.Trim();
        var sb = new StringBuilder();
        if (en)
        {
            sb.AppendLine("A message came to the player in the game's chat. Translate it and suggest replies the player can send.");
            sb.AppendLine($"From: {who ?? "unknown"}. Chat: {ChannelName(req.Channel, true)}.");
            if (me != null) sb.AppendLine("The player: " + me);
            sb.AppendLine("Format (write nothing else):");
            sb.AppendLine("Line 1: the message in English, one line (abbreviations spelled out briefly in parentheses if needed; if it is already English, what it means).");
            sb.AppendLine("Then at most 3 lines: @yanit <a short, natural English reply the player could type in chat>");
            sb.AppendLine("- Make the replies different (for example yes / no / a question back) and fit them to the player (level, class, zone, group).");
            sb.AppendLine("- At most 120 characters each, the way WoW players write in chat; common abbreviations are fine. No | character.");
            sb.AppendLine("- Write @yanit exactly like this (a fixed keyword, do not translate it). If no reply makes sense (an advert, a system text), write none.");
            sb.AppendLine("Example: @yanit Sure, inv me please");
            sb.AppendLine();
            sb.Append("MESSAGE: ").Append(req.Question);
            return sb.ToString();
        }
        sb.AppendLine("Oyuncuya oyunun sohbetinde bir mesaj geldi. Mesajı çevir ve oyuncunun gönderebileceği cevaplar öner.");
        sb.AppendLine($"Yazan: {who ?? "bilinmiyor"}. Kanal: {ChannelName(req.Channel, false)}.");
        if (me != null) sb.AppendLine("Oyuncu: " + me);
        sb.AppendLine("Biçim (başka hiçbir şey yazma):");
        sb.AppendLine("1. satır: mesajın Türkçesi, tek satır (kısaltmalar gerekirse parantez içinde kısaca açık; mesaj zaten Türkçeyse anlamı).");
        sb.AppendLine("Sonra en fazla 3 satır: @yanit <oyuncunun sohbete yazabileceği kısa, doğal İngilizce cevap> | <Türkçe anlamı>");
        sb.AppendLine("- Cevaplar birbirinden farklı olsun (ör. evet / hayır / karşı soru) ve oyuncuya uysun (seviye, sınıf, bölge, grup).");
        sb.AppendLine("- Her İngilizce cevap en fazla 120 harf, WoW oyuncularının sohbette yazdığı gibi; yaygın kısaltmalar olur. Cevabın içinde | olmasın.");
        sb.AppendLine("- Anahtar kelimeyi (@yanit) aynen böyle yaz, çevirme. Cevap anlamsızsa (reklam, sistem yazısı) hiç yazma.");
        sb.AppendLine("Örnek: @yanit Sure, inv me please | Tabii, davet et lütfen");
        sb.AppendLine();
        sb.Append("MESAJ: ").Append(req.Question);
        return sb.ToString();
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

    const string PointsRuleEn =
@"MAP POINTS (the player does not see these lines, the addon turns them into buttons on the map):
If your answer sends the player to a specific place (an NPC, a quest objective, a cave entrance and so on), add one line per place at the very end of your answer:
@nokta <zone name> | <x> | <y> | <short label in the answer language>
Example: @nokta Elwynn Forest | 42.1 | 65.9 | Marshal Dughan
- Write @nokta exactly like this (a fixed keyword, do not translate it).
- Write the zone name as it appears in the GAME CONTEXT or in the game.
- At most 3 lines. If there is no specific place, add none.
- Keep writing the coordinates in the normal text too; these lines are only an extra.";
}
