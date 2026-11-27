using System.Text.Json;

namespace ClaudeWowKoprusu;

// Oyundaki her sohbetin (addon'un sohbet anahtarı) hangi Claude Code oturumunda
// sürdüğü. %APPDATA%\ClaudeChat\oturumlar.json dosyasında kalır; uygulama yeniden
// açılınca da aynı oturumdan devam edilir. Oturumların kendisi Claude Code'un
// klasöründe durur (claude --resume ile açılabilir).
static class Oturumlar
{
    public class Kayit
    {
        public string Id { get; set; }      // Claude Code oturum kimliği (uuid)
        public int Turns { get; set; }      // bu oturumda sorulan soru sayısı
        public DateTime Used { get; set; }  // son kullanım (UTC)
        public string Name { get; set; }    // oyundaki sohbetin adı (yalnız gösterim için)
    }

    const int Keep = 200; // en eski kullanılanlar silinir (Claude oturumu durur, yalnız eşleşme unutulur)
    static readonly object gate = new();
    static Dictionary<string, Kayit> map;

    static Dictionary<string, Kayit> Map()
    {
        if (map != null) return map;
        try
        {
            if (File.Exists(Yollar.SessionsFile))
                map = JsonSerializer.Deserialize<Dictionary<string, Kayit>>(File.ReadAllText(Yollar.SessionsFile));
        }
        catch { /* bozuksa baştan */ }
        map ??= new();
        return map;
    }

    public static Kayit Get(string chat)
    {
        lock (gate) return Map().TryGetValue(chat, out var k) ? k : null;
    }

    public static void Set(string chat, string id, int turns, string name = null)
    {
        lock (gate)
        {
            var m = Map();
            name = string.IsNullOrWhiteSpace(name) ? (m.TryGetValue(chat, out var before) ? before.Name : null) : name.Trim();
            m[chat] = new Kayit { Id = id, Turns = turns, Used = DateTime.UtcNow, Name = name };
            foreach (var old in m.OrderByDescending(p => p.Value.Used).Skip(Keep).Select(p => p.Key).ToList())
                m.Remove(old);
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
    public static List<(string Chat, Kayit Kayit)> All()
    {
        lock (gate)
            return Map().OrderByDescending(p => p.Value.Used).Select(p => (p.Key, p.Value)).ToList();
    }

    static void Save(Dictionary<string, Kayit> m)
    {
        Directory.CreateDirectory(Yollar.DataDir);
        Dosya.WriteAtomic(Yollar.SessionsFile, JsonSerializer.Serialize(m, new JsonSerializerOptions { WriteIndented = true }));
    }
}
