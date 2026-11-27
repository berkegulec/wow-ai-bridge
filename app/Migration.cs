using Microsoft.Win32;

namespace WowAiBridge;

// Eski (Türkçe) adlardan geçiş: 0.6.0'a kadar veri dosyaları, geçici klasör ve Windows
// açılışındaki kayıt Türkçe adlıydı. Her açılışta çalışır; taşınacak bir şey yoksa hiçbir
// şeye dokunmaz. Eski exe'nin kısayolu ve komut satırı adları için: Program.OldFlags.
static class Migration
{
    // %APPDATA%\ClaudeChat içindeki eski ad ve yeni yol. disposable: ikisi birden varsa eskisi
    // silinir (kayıtlar, simge); veri dosyalarında ikisi birden varsa eskisine dokunulmaz.
    static (string Old, string New, bool Disposable)[] DataFiles() => new[]
    {
        ("ayarlar.json", Paths.ConfigFile, false),
        ("sistem-istemi.txt", Paths.SystemPromptFile, false),
        ("cevaplar.json", Paths.AnswersFile, false),
        ("gecmis.jsonl", Paths.HistoryFile, false),
        ("oturumlar.json", Paths.SessionsFile, false),
        ("oyun-sinama.txt", Paths.GameTestFile, true),
        ("kayit.log", Paths.LogFile, true),
        ("simge.ico", Paths.IconFile, true),
        ("ses-motoru.log", Paths.VoiceLogFile, true), // ses motorunun eski sürümü yazar
    };

    const string OldSandbox = "claude-wow-koprusu";
    public const string OldRunValue = "ClaudeWowKoprusu";

    public static void Files()
    {
        foreach (var (old, target, disposable) in DataFiles())
        {
            try
            {
                string from = Path.Combine(Paths.DataDir, old);
                if (!File.Exists(from)) continue;
                if (!File.Exists(target)) File.Move(from, target);
                else if (disposable) File.Delete(from);
            }
            catch { /* kilitli ya da izin yok: bir sonraki açılışta yeniden denenir */ }
        }
        try
        {
            // Eski boş çalışma klasörü: yalnız geçici istem dosyaları ve küçültülmüş ekran görüntüleri.
            var dir = new DirectoryInfo(Path.Combine(Path.GetTempPath(), OldSandbox));
            if (dir.Exists && (dir.Attributes & FileAttributes.ReparsePoint) == 0) dir.Delete(true);
        }
        catch { }
    }

    // Windows açılışındaki eski kayıt silinir, yerine bu exe yazılır (açılış açıksa).
    public static void AutoStart()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(Installer.RunKey, writable: true);
            if (key?.GetValue(OldRunValue) == null) return;
            key.DeleteValue(OldRunValue, false);
            Installer.AutoStart = true;
        }
        catch { }
    }
}
