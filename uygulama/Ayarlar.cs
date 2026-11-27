using System.Text.Json;

namespace ClaudeWowKoprusu;

// Uygulama ayarları: %APPDATA%\ClaudeChat\ayarlar.json
class Ayarlar
{
    public string WowDir { get; set; }
    public string Model { get; set; } = "sonnet"; // "" = Claude Code'un kendi varsayılanı
    public string Length { get; set; } = "normal"; // kisa | normal | detayli
    public bool Web { get; set; } = true;
    public bool Ascii { get; set; } = false;
    public bool KeepInTray { get; set; } = true;
    public string ClaudePath { get; set; }
    public int TimeoutSeconds { get; set; } = 180;
    public bool ReadAloud { get; set; } = false; // cevaplar gelince sesli oku
    public string SpeechVoice { get; set; } = ""; // ses belirteci kimliği; "" = otomatik (Türkçe varsa)
    public int SpeechRate { get; set; } = 0; // -10 (yavaş) .. 10 (hızlı)

    static readonly JsonSerializerOptions Json = new() { WriteIndented = true };

    // Tek bir çağrı için değiştirilecek kopya (ör. çeviride web araması kapalı).
    public Ayarlar Copy() => (Ayarlar)MemberwiseClone();

    public static Ayarlar Load()
    {
        try
        {
            if (File.Exists(Yollar.ConfigFile))
                return JsonSerializer.Deserialize<Ayarlar>(File.ReadAllText(Yollar.ConfigFile)) ?? new Ayarlar();
        }
        catch { /* bozuk dosya: varsayılanlar */ }
        return new Ayarlar();
    }

    public void Save()
    {
        Directory.CreateDirectory(Yollar.DataDir);
        Dosya.WriteAtomic(Yollar.ConfigFile, JsonSerializer.Serialize(this, Json));
    }

    public static readonly (string Key, string Label)[] Models =
    {
        ("sonnet", "Sonnet (önerilen: hızlı ve iyi)"),
        ("opus", "Opus (en akıllı, daha yavaş)"),
        ("haiku", "Haiku (en hızlı)"),
        ("", "Claude Code'un varsayılanı"),
    };

    public static readonly (string Key, string Label)[] Lengths =
    {
        ("kisa", "Kısa (2-3 satır)"),
        ("normal", "Normal (3-6 satır)"),
        ("detayli", "Detaylı (gerekirse 10-15 satır)"),
    };

    public static string ModelLabel(string key)
    {
        return key switch
        {
            "sonnet" => "Sonnet",
            "opus" => "Opus",
            "haiku" => "Haiku",
            _ => "Varsayılan",
        };
    }
}

static class Dosya
{
    // Önce geçici dosyaya yazar, sonra yerine taşır: oyun yarım dosya okumaz.
    public static void WriteAtomic(string file, byte[] content)
    {
        string tmp = file + ".tmp-" + Environment.ProcessId;
        File.WriteAllBytes(tmp, content);
        for (int i = 0; ; i++)
        {
            try
            {
                File.Move(tmp, file, true);
                return;
            }
            catch (IOException) when (i < 5)
            {
                Thread.Sleep(60); // oyun o an okuyorsa kısa bir an kilitli olabilir
            }
        }
    }

    public static void WriteAtomic(string file, string content) =>
        WriteAtomic(file, new System.Text.UTF8Encoding(false).GetBytes(content));

    // 16 bit mono PCM, sessiz WAV: oyun bunu "çalınabilir" görür.
    public static byte[] SilentWav(int ms = 300, int rate = 22050)
    {
        int samples = rate * ms / 1000;
        int dataLen = samples * 2;
        var buf = new byte[44 + dataLen];
        void Text(int at, string s) { for (int i = 0; i < s.Length; i++) buf[at + i] = (byte)s[i]; }
        void U32(int at, int v) => BitConverter.GetBytes(v).CopyTo(buf, at);
        void U16(int at, short v) => BitConverter.GetBytes(v).CopyTo(buf, at);
        Text(0, "RIFF"); U32(4, 36 + dataLen); Text(8, "WAVE");
        Text(12, "fmt "); U32(16, 16); U16(20, 1); U16(22, 1); U32(24, rate); U32(28, rate * 2); U16(32, 2); U16(34, 16);
        Text(36, "data"); U32(40, dataLen);
        return buf;
    }

    public static readonly byte[] Empty = Array.Empty<byte>();
}
