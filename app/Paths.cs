using System.Text.RegularExpressions;

namespace WowAiBridge;

// Uygulamanın ve oyunun dosya yolları.
static class Paths
{
    public static string DataDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ClaudeChat");
    public static string TtsInbox => Path.Combine(DataDir, "tts-inbox");
    public static string ConfigFile => Path.Combine(DataDir, "settings.json");
    public static string SystemPromptFile => Path.Combine(DataDir, "system-prompt.txt");
    public static string AnswersFile => Path.Combine(DataDir, "answers.json");
    public static string LogFile => Path.Combine(DataDir, "log.txt");
    public static string HistoryFile => Path.Combine(DataDir, "history.jsonl"); // her satır bir soru-cevap
    public static string SessionsFile => Path.Combine(DataDir, "sessions.json"); // oyun sohbeti -> Claude oturumu
    public static string GameTestFile => Path.Combine(DataDir, "game-test.txt"); // /claude test sonuçları
    public static string IconFile => Path.Combine(DataDir, "icon.ico");
    public static string VoiceLogFile => Path.Combine(DataDir, "voice-engine.log"); // ses motorunun tanı kaydı (voice\ClaudeChatVoice.cs yazar)
    // Claude Code'un okuyup değiştirebileceği hiçbir şey olmayan boş çalışma klasörü.
    public static string SandboxDir => Path.Combine(Path.GetTempPath(), "wow-ai-bridge-sandbox");

    public static string AppDir => AppContext.BaseDirectory;
    public static string BundledAddonDir => Path.Combine(AppDir, "addon", "ClaudeChat");
    public static string BundledVoiceDll => Path.Combine(AppDir, "voice", "ClaudeChatVoice.dll");
    // Yalnız yöneticilerin yazabildiği yer: sistem genelindeki ses buradan yüklenir.
    public static string MachineVoiceDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "ClaudeChat");
    public static string MachineVoiceDll => Path.Combine(MachineVoiceDir, "ClaudeChatVoice.dll");

    public const int Slots = 300; // addon'daki K.SLOTS ile aynı olmalı
    public const int Signals = 500;

    public static string AddOnsDir(string wow) => Path.Combine(wow, "Interface", "AddOns");
    public static string AddonDir(string wow) => Path.Combine(AddOnsDir(wow), "ClaudeChat");
    public static string SigDir(string wow) => Path.Combine(AddonDir(wow), "sig");
    public static string SlotName(int i) => $"ClaudeChat_S{i:00}";
    public static string SlotDir(string wow, int i) => Path.Combine(AddOnsDir(wow), SlotName(i));
    public static string Signal(string wow, int i) => Path.Combine(SigDir(wow), $"{i:000}.wav");
    public static string StatusFile(string wow, string name) => Path.Combine(SigDir(wow), name + ".wav");

    public static bool IsWowDir(string dir) =>
        !string.IsNullOrWhiteSpace(dir) && File.Exists(Path.Combine(dir, "Wow.exe"));

    // WoW Forever klasörünü bulur: önce Battle.net'in kayıtları, sonra bilinen yerler.
    public static string DetectWow()
    {
        var roots = new List<string>();
        try
        {
            string db = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Battle.net", "Agent", "product.db");
            if (File.Exists(db))
            {
                string text = System.Text.Encoding.UTF8.GetString(File.ReadAllBytes(db));
                foreach (Match m in Regex.Matches(text, @"[A-Za-z]:[\\/][^\x00-\x1f""]{0,200}?World of Warcraft"))
                    roots.Add(m.Value.Replace('/', '\\'));
            }
        }
        catch { /* okunamadı: bilinen yerlere bak */ }
        foreach (var drive in new[] { "C", "D", "E", "F", "G" })
        {
            roots.Add($@"{drive}:\Program Files (x86)\World of Warcraft");
            roots.Add($@"{drive}:\Program Files\World of Warcraft");
            roots.Add($@"{drive}:\World of Warcraft");
            roots.Add($@"{drive}:\Games\World of Warcraft");
        }
        foreach (var root in roots.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            string forever = Path.Combine(root, "_forever_");
            if (IsWowDir(forever)) return forever;
        }
        return null;
    }

    // Oyun açık mı. wowDir verilirse yalnız o klasördeki Wow.exe sayılır (açık bir retail ya da
    // classic istemcisi Forever sayılmasın). window: penceresi de olmalı; oyun kapanırken pencere
    // gider ama süreç bir süre kalabilir, durum satırı o an "kapalı" desin. Yolu okunamayan süreç
    // (oyun yönetici olarak açılmış) klasöre bakılmadan sayılır.
    public static bool IsWowRunning(string wowDir = null, bool window = false)
    {
        string dir = null;
        try
        {
            if (!string.IsNullOrWhiteSpace(wowDir))
                dir = Path.GetFullPath(wowDir).TrimEnd('\\', '/') + Path.DirectorySeparatorChar;
        }
        catch { }
        foreach (var p in System.Diagnostics.Process.GetProcessesByName("Wow"))
        {
            using (p)
            {
                try
                {
                    if (p.HasExited || (window && p.MainWindowHandle == IntPtr.Zero)) continue;
                }
                catch { if (window) continue; }
                if (dir != null)
                {
                    string path = null;
                    try { path = p.MainModule?.FileName; } catch { }
                    if (path != null && !path.StartsWith(dir, StringComparison.OrdinalIgnoreCase)) continue;
                }
                return true;
            }
        }
        return false;
    }
}
