using System.Text.Json;

namespace WowAiBridge;

// Oyundaki her sohbetin (addon'un sohbet anahtarı) hangi Claude Code oturumunda
// sürdüğü. %APPDATA%\ClaudeChat\sessions.json dosyasında kalır; uygulama yeniden
// açılınca da aynı oturumdan devam edilir. Oturumların kendisi Claude Code'un
// klasöründe durur (claude --resume ile açılabilir).
static class Sessions
{
    public class Entry
    {
        public string Id { get; set; }      // Claude Code oturum kimliği (uuid)
        public int Turns { get; set; }      // bu oturumda sorulan soru sayısı
        public DateTime Used { get; set; }  // son kullanım (UTC)
        public string Name { get; set; }    // oyundaki sohbetin adı (yalnız gösterim için)
        public int Tokens { get; set; }     // son sorudaki bağlam (token); özetten sonra özetin boyu
        public int Window { get; set; }     // modelin bağlam penceresi (token)
        public string Lang { get; set; }    // son sorunun dili (özetlerken sistem istemi bu dilde)
        public DateTime? CompactedAt { get; set; } // son özet (UTC); Used'dan sonraysa Tokens özetin boyudur
        public int Compactions { get; set; } // bu oturumda kaç kez özetlendi
        public int CompactFrom { get; set; } // son özetten önceki bağlam (token)
        public int CompactTo { get; set; }   // son özetin boyu (token)
        // Hafızası kapalıyken bu sohbette sorulanlar (oturumda yok): hafıza açılınca ilk soruyla
        // oturuma aktarılır, sonra silinir (Set yeni kayıt yazar).
        public List<Bridge.Turn> Missed { get; set; }
    }

    const int KeepMissed = 20; // satır (10 soru-cevap); fazlası en eskiden atılır

    const int Keep = 200; // en eski kullanılanlar silinir (Claude oturumu durur, yalnız eşleşme unutulur)
    static readonly object gate = new();
    static Dictionary<string, Entry> map;

    static Dictionary<string, Entry> Map()
    {
        if (map != null) return map;
        try
        {
            if (File.Exists(Paths.SessionsFile))
                map = JsonSerializer.Deserialize<Dictionary<string, Entry>>(File.ReadAllText(Paths.SessionsFile));
        }
        catch { /* bozuksa baştan */ }
        map ??= new();
        return map;
    }

    public static Entry Get(string chat)
    {
        lock (gate) return Map().TryGetValue(chat, out var k) ? k : null;
    }

    public static void Set(string chat, string id, int turns, string name = null, int tokens = 0, int window = 0, string lang = null)
    {
        lock (gate)
        {
            var m = Map();
            m.TryGetValue(chat, out var before);
            name = string.IsNullOrWhiteSpace(name) ? before?.Name : name.Trim();
            bool same = before != null && before.Id == id; // aynı oturum: özet bilgisi kalır
            m[chat] = new Entry
            {
                Id = id, Turns = turns, Used = DateTime.UtcNow, Name = name, Tokens = tokens, Window = window,
                Lang = lang ?? before?.Lang,
                CompactedAt = same ? before.CompactedAt : null, Compactions = same ? before.Compactions : 0,
                CompactFrom = same ? before.CompactFrom : 0, CompactTo = same ? before.CompactTo : 0,
            };
            foreach (var old in m.OrderByDescending(p => p.Value.Used).Skip(Keep).Select(p => p.Key).ToList())
                m.Remove(old);
            Save(m);
        }
    }

    // Özet bitti: oturum hâlâ aynıysa bağlamı özetin boyu olur (sıradaki soru gerçeğini ölçer).
    public static void Compacted(string chat, string id, string newId, int from, int tokens)
    {
        lock (gate)
        {
            var m = Map();
            if (!m.TryGetValue(chat, out var k) || k.Id != id) return;
            if (!string.IsNullOrEmpty(newId)) k.Id = newId;
            k.Tokens = tokens;
            k.CompactFrom = from;
            k.CompactTo = tokens;
            k.CompactedAt = DateTime.UtcNow;
            k.Compactions++;
            Save(m);
        }
    }

    // Oturumu olan sohbette hafıza kapalıyken sorulan soru ve cevabı (oturumu yoksa bir şey yapmaz).
    public static void AddMissed(string chat, string question, string answer)
    {
        lock (gate)
        {
            var m = Map();
            if (!m.TryGetValue(chat, out var k)) return;
            k.Missed ??= new();
            k.Missed.Add(new Bridge.Turn { Role = "oyuncu", Text = Short(question) });
            k.Missed.Add(new Bridge.Turn { Role = "claude", Text = Short(answer) });
            if (k.Missed.Count > KeepMissed) k.Missed.RemoveRange(0, k.Missed.Count - KeepMissed);
            Save(m);
        }
    }

    static string Short(string text)
    {
        text = (text ?? "").Trim();
        return text.Length > 800 ? text[..800] + "…" : text;
    }

    // Bağlamı bilinmeyen eski kayıt için oturum dosyasından okunan değer (son kullanım değişmez).
    public static void SetTokens(string chat, string id, int tokens)
    {
        lock (gate)
        {
            var m = Map();
            if (!m.TryGetValue(chat, out var k) || k.Id != id || k.Tokens > 0) return;
            k.Tokens = tokens;
            Save(m);
        }
    }

    public static void Remove(string chat)
    {
        lock (gate)
        {
            var m = Map();
            if (m.Remove(chat)) Save(m);
        }
    }

    public static int Count
    {
        get { lock (gate) return Map().Count; }
    }

    // En son kullanılan önce: (sohbet anahtarı, kayıt).
    public static List<(string Chat, Entry Entry)> All()
    {
        lock (gate)
            return Map().OrderByDescending(p => p.Value.Used).Select(p => (p.Key, p.Value)).ToList();
    }

    static void Save(Dictionary<string, Entry> m)
    {
        Directory.CreateDirectory(Paths.DataDir);
        FileUtil.WriteAtomic(Paths.SessionsFile, JsonSerializer.Serialize(m, new JsonSerializerOptions { WriteIndented = true }));
    }
}
