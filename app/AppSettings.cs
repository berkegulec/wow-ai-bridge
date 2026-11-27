using System.Text.Json;

namespace WowAiBridge;

// Uygulama ayarları: %APPDATA%\ClaudeChat\settings.json
class AppSettings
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
    public string SpeechVoice { get; set; } = ""; // ses belirteci kimliği; "" = otomatik (metnin diline göre)
    public int SpeechRate { get; set; } = 0; // -10 (yavaş) .. 10 (hızlı)
    public string Language { get; set; } = "auto"; // arayüz dili: auto | tr | en (cevap dili oyundan gelir)
    // Hafızası açık sohbetin oturumu bu bağlama (token) ulaşınca arka planda özetlenir (/compact); 0 = kapalı.
    public int CompactAt { get; set; } = 150000;

    static readonly JsonSerializerOptions Json = new() { WriteIndented = true };

    // Tek bir çağrı için değiştirilecek kopya (ör. çeviride web araması kapalı).
    public AppSettings Copy() => (AppSettings)MemberwiseClone();

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(Paths.ConfigFile))
                return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(Paths.ConfigFile)) ?? new AppSettings();
        }
        catch { /* bozuk dosya: varsayılanlar */ }
        return new AppSettings();
    }

    public void Save()
    {
        Directory.CreateDirectory(Paths.DataDir);
        FileUtil.WriteAtomic(Paths.ConfigFile, JsonSerializer.Serialize(this, Json));
    }

    // Her okunuşta yeniden kurulur (statik alan değil): etiketler o anki arayüz dilinde olsun,
    // Locale de ayarları okurken bu sınıfın statik kurulumuna takılmasın.
    public static (string Key, string Label)[] Models => new[]
    {
        ("sonnet", Locale.T("Sonnet (önerilen: hızlı ve iyi)", "Sonnet (recommended: fast and good)")),
        ("opus", Locale.T("Opus (en akıllı, daha yavaş)", "Opus (smartest, slower)")),
        ("haiku", Locale.T("Haiku (en hızlı)", "Haiku (fastest)")),
        ("", Locale.T("Claude Code'un varsayılanı", "Claude Code default")),
    };

    public static (string Key, string Label)[] Lengths => new[]
    {
        ("kisa", Locale.T("Kısa (2-3 satır)", "Short (2-3 lines)")),
        ("normal", Locale.T("Normal (3-6 satır)", "Normal (3-6 lines)")),
        ("detayli", Locale.T("Detaylı (gerekirse 10-15 satır)", "Detailed (up to 10-15 lines)")),
    };

    // Bir soru oturuma ~4-5 bin token ekler (soru, oyun bağlamı, cevap); soru sayıları ona göre.
    public static (int Key, string Label)[] CompactLevels => new[]
    {
        (75000, Locale.T("75 bin token'da özetle (~15 soru, az kullanım)", "At 75k tokens (~15 questions, light use)")),
        (150000, Locale.T("150 bin token'da özetle (~30 soru, önerilen)", "At 150k tokens (~30 questions, recommended)")),
        (300000, Locale.T("300 bin token'da özetle (~60 soru, uzun hafıza)", "At 300k tokens (~60 questions, long memory)")),
        (0, Locale.T("Özetleme (sorular gittikçe yavaşlar)", "Never (questions get slower over time)")),
    };

    // Oyunun ayarlarında görünen model adı (posta kutusundaki app.model).
    public static string ModelLabel(string key)
    {
        return key switch
        {
            "sonnet" => "Sonnet",
            "opus" => "Opus",
            "haiku" => "Haiku",
            _ => Locale.T("Varsayılan", "Default"),
        };
    }
}

static class FileUtil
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
