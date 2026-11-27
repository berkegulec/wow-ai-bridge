using System.ComponentModel;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace ClaudeWowKoprusu;

// Addon'u oyuna kurar, görünmez sesi Windows'a tanıtır, Windows açılışını ayarlar.
static class Kurulum
{
    // ---- Addon --------------------------------------------------------------

    static string TocVersion(string tocFile)
    {
        if (!File.Exists(tocFile)) return null;
        var m = Regex.Match(File.ReadAllText(tocFile), @"^## Version:\s*(.+)$", RegexOptions.Multiline);
        return m.Success ? m.Groups[1].Value.Trim() : null;
    }

    public static string BundledAddonVersion => TocVersion(Path.Combine(Yollar.BundledAddonDir, "ClaudeChat.toc"));
    public static string InstalledAddonVersion(string wow) => TocVersion(Path.Combine(Yollar.AddonDir(wow), "ClaudeChat.toc"));

    // Ana addon, zil/nabız dosyaları ve posta kutularının hepsi yerinde mi?
    public static bool IsAddonComplete(string wow) =>
        InstalledAddonVersion(wow) != null &&
        File.Exists(Path.Combine(Yollar.AddonDir(wow), "Kopru.lua")) &&
        File.Exists(Yollar.Signal(wow, Yollar.Signals)) &&
        File.Exists(Yollar.StatusFile(wow, "st")) &&
        File.Exists(Path.Combine(Yollar.SlotDir(wow, Yollar.Slots), "Inbox.lua"));

    public static void InstallAddon(string wow, Kopru kopru, Ayarlar cfg)
    {
        string addon = Yollar.AddonDir(wow);
        Directory.CreateDirectory(addon);
        foreach (var file in Directory.GetFiles(Yollar.BundledAddonDir))
            File.Copy(file, Path.Combine(addon, Path.GetFileName(file)), true);
        // Addon'la gelen açık lisanslı font (Noto Sans) ve lisansı.
        string bundledFonts = Path.Combine(Yollar.BundledAddonDir, "Fonts");
        if (Directory.Exists(bundledFonts))
        {
            Directory.CreateDirectory(Path.Combine(addon, "Fonts"));
            foreach (var file in Directory.GetFiles(bundledFonts))
                File.Copy(file, Path.Combine(addon, "Fonts", Path.GetFileName(file)), true);
        }
        // İlk sürümün (pano + PowerShell) kalıntıları.
        foreach (var old in new[] { "kopru" })
        {
            string dir = Path.Combine(addon, old);
            if (Directory.Exists(dir)) Directory.Delete(dir, true);
        }
        string readme = Path.Combine(addon, "BENIOKU.md");
        if (File.Exists(readme)) File.Delete(readme);
        CopyTurkishFont(wow, addon);

        // Oyun yalnız açılışta var olan dosyaları görür: hepsi şimdi oluşturulur.
        string sig = Yollar.SigDir(wow);
        Directory.CreateDirectory(sig);
        Dosya.WriteAtomic(Path.Combine(sig, "ok.wav"), Dosya.SilentWav());
        Dosya.WriteAtomic(Yollar.StatusFile(wow, "st"), Dosya.SilentWav());
        foreach (var name in new[] { "beat1", "beat2", "need-login", "problem", "web" })
            if (!File.Exists(Yollar.StatusFile(wow, name))) Dosya.WriteAtomic(Yollar.StatusFile(wow, name), Dosya.Empty);
        for (int i = 1; i <= Yollar.Signals; i++)
            if (!File.Exists(Yollar.Signal(wow, i))) Dosya.WriteAtomic(Yollar.Signal(wow, i), Dosya.Empty);

        string iface = Regex.Match(File.ReadAllText(Path.Combine(Yollar.BundledAddonDir, "ClaudeChat.toc")), @"^## Interface:\s*(.+)$", RegexOptions.Multiline).Groups[1].Value.Trim();
        if (iface == "") iface = "16001";
        string emptyInbox = Kopru.InboxSource(Array.Empty<Kopru.StoredAnswer>(), cfg);
        for (int i = 1; i <= Yollar.Slots; i++)
        {
            string dir = Yollar.SlotDir(wow, i);
            Directory.CreateDirectory(dir);
            // Addon listesindeki ad: oyun istemcinin diline uyan -xxXX satırını seçer, yoksa düzünü.
            File.WriteAllText(Path.Combine(dir, Yollar.SlotName(i) + ".toc"), string.Join("\n",
                $"## Interface: {iface}",
                $"## Title: |cff888888AI Chat · mailbox {i:00}|r",
                $"## Title-trTR: |cff888888AI Sohbet · posta kutusu {i:00}|r",
                "## Notes: AI Chat internal file. Do not disable.",
                "## Notes-trTR: AI Sohbet'in iç dosyası. Kapatma.",
                "## LoadOnDemand: 1",
                "## Dependencies: ClaudeChat",
                "## Group: ClaudeChat",
                "",
                "Inbox.lua",
                ""), new UTF8Encoding(false));
            if (!File.Exists(Path.Combine(dir, "Inbox.lua"))) Dosya.WriteAtomic(Path.Combine(dir, "Inbox.lua"), emptyInbox);
        }
        try { kopru.Publish(cfg); } catch { /* henüz cevap yok */ }
    }

    // WoWTR kuruluysa Türkçe fontunu addon'umuzun Fonts klasörüne kopyalar: WoWTR sonradan
    // kapatılsa ya da silinse de sohbet penceresi Türkçe harfleri gösterir. Font lisanslıdır
    // (ITC Friz Quadrata, WoWTR'nin Türkçe hâli); uygulamayla dağıtılmaz, repoda yoktur.
    public static bool CopyTurkishFont(string wow, string addon)
    {
        try
        {
            string source = Path.Combine(Yollar.AddOnsDir(wow), "WoWTR", "Assets", "Fonts", "frizquadrata_tr.ttf");
            if (!File.Exists(source)) return false;
            string dir = Path.Combine(addon, "Fonts");
            Directory.CreateDirectory(dir);
            File.Copy(source, Path.Combine(dir, "frizquadrata_tr.ttf"), true);
            return true;
        }
        catch
        {
            return false; // font olmadan da çalışır (oyunun fontu)
        }
    }

    // ---- Görünmez ses (SAPI) -------------------------------------------------

    const string VoiceName = "ClaudeChat";
    const string Clsid = "{42C173FB-FA48-4AF3-8AE5-0F50145CC7A4}";
    const string EngineClass = "ClaudeChat.Ses.Engine";
    const string EngineAssembly = "ClaudeChatSes, Version=1.0.0.0, Culture=neutral, PublicKeyToken=null";
    const string TokenKey = @"SOFTWARE\Microsoft\Speech\Voices\Tokens\" + VoiceName;
    const string ClsidKey = @"SOFTWARE\Classes\CLSID\" + Clsid;

    public static bool IsVoiceInstalled()
    {
        try
        {
            using var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64);
            using var token = hklm.OpenSubKey(TokenKey);
            using var cls = hklm.OpenSubKey(ClsidKey + @"\InprocServer32");
            return token != null && cls != null && File.Exists(Yollar.MachineVoiceDll);
        }
        catch { return false; }
    }

    static string RegFile()
    {
        string codeBase = "file:///" + Yollar.MachineVoiceDll.Replace('\\', '/');
        string t = @"HKEY_LOCAL_MACHINE\" + TokenKey;
        string c = @"HKEY_LOCAL_MACHINE\" + ClsidKey;
        return string.Join("\r\n",
            "Windows Registry Editor Version 5.00", "",
            $"[{t}]", $"@=\"{VoiceName}\"", $"\"409\"=\"{VoiceName}\"", $"\"CLSID\"=\"{Clsid}\"", "",
            $"[{t}\\Attributes]", $"\"Name\"=\"{VoiceName}\"", "\"Gender\"=\"Female\"", "\"Age\"=\"Adult\"",
            "\"Language\"=\"409\"", "\"Vendor\"=\"Claude WoW Koprusu\"", "",
            $"[-{c}]", "",
            $"[{c}]", $"@=\"{EngineClass}\"", "",
            $"[{c}\\InprocServer32]", "@=\"mscoree.dll\"", "\"ThreadingModel\"=\"Both\"",
            $"\"Class\"=\"{EngineClass}\"", $"\"Assembly\"=\"{EngineAssembly}\"",
            "\"RuntimeVersion\"=\"v4.0.30319\"", $"\"CodeBase\"=\"{codeBase}\"", "");
    }

    static string Q(string s) => "'" + s.Replace("'", "''") + "'";

    // Yönetici olarak çalışan adım: motoru yalnız yöneticilerin yazabildiği
    // Program Files klasörüne kopyalar, kopyanın SHA-256'sını doğrular, kaydeder.
    static string InstallScript(string sourceDll, string sha256) => string.Join("\r\n",
        "$ErrorActionPreference = 'Stop'",
        $"$dir = {Q(Yollar.MachineVoiceDir)}",
        $"$dll = {Q(Yollar.MachineVoiceDll)}",
        "function IsLink($p) { try { ([int][IO.File]::GetAttributes($p) -band 1024) -ne 0 } catch { $false } }",
        "if (IsLink $dir) { exit 21 }",
        "New-Item -ItemType Directory -Force -Path $dir | Out-Null",
        "if (IsLink $dir) { exit 21 }",
        "$new = \"$dll.new\"",
        $"Copy-Item -LiteralPath {Q(sourceDll)} -Destination $new -Force",
        $"if ((Get-FileHash -LiteralPath $new -Algorithm SHA256).Hash -ne {Q(sha256)}) {{ Remove-Item -LiteralPath $new -Force; exit 22 }}",
        "if (Test-Path -LiteralPath $dll) { try { Remove-Item -LiteralPath $dll -Force } catch { Rename-Item -LiteralPath $dll -NewName ('ClaudeChatSes.dll.old-' + [DateTime]::UtcNow.Ticks) } }",
        "Move-Item -LiteralPath $new -Destination $dll -Force",
        "Get-ChildItem -LiteralPath $dir -Filter 'ClaudeChatSes.dll.old-*' | ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force } catch { } }",
        "$reg = Join-Path $dir ('ses-' + [Guid]::NewGuid().ToString('N') + '.reg')",
        $"[IO.File]::WriteAllText($reg, {Q(RegFile())}, [Text.Encoding]::Unicode)",
        // reg.exe başarı mesajını stderr'e yazar; 'Stop' bunu hata sanmasın.
        "$ErrorActionPreference = 'Continue'",
        "& (Join-Path $env:SystemRoot 'System32\\reg.exe') import $reg /reg:64 | Out-Null",
        "$code = $LASTEXITCODE",
        "Remove-Item -LiteralPath $reg -Force",
        "if ($code -ne 0) { exit 23 }",
        "exit 0");

    static string UninstallScript() => string.Join("\r\n",
        $"& (Join-Path $env:SystemRoot 'System32\\reg.exe') delete {Q(@"HKLM\" + TokenKey)} /f /reg:64 2>$null | Out-Null",
        $"& (Join-Path $env:SystemRoot 'System32\\reg.exe') delete {Q(@"HKLM\" + ClsidKey)} /f /reg:64 2>$null | Out-Null",
        $"$dir = {Q(Yollar.MachineVoiceDir)}",
        "function IsLink($p) { try { ([int][IO.File]::GetAttributes($p) -band 1024) -ne 0 } catch { $false } }",
        "if ((Test-Path -LiteralPath $dir) -and -not (IsLink $dir)) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }",
        "exit 0");

    static string ElevatedError(int code) => code switch
    {
        21 => Dil.T("korumalı klasör bir bağlantı (link)", "the protected folder is a link"),
        22 => Dil.T("kopyalanan ses dosyası derlenenle aynı değil (SHA-256)", "the copied voice file does not match the built one (SHA-256)"),
        23 => Dil.T("kayıt defterine yazılamadı", "could not write to the registry"),
        30 => Dil.T("yönetici betiği çalışmadan önce değiştirilmiş", "the administrator script was changed before it ran"),
        _ => Dil.T("çıkış kodu ", "exit code ") + code,
    };

    // Betiği dosyaya yazar; yönetici olarak çalışan küçük önyükleyici dosyanın
    // SHA-256'sını kontrol edip aynı baytları bellekten çalıştırır.
    static void RunElevated(string script)
    {
        Directory.CreateDirectory(Yollar.DataDir);
        string file = Path.Combine(Path.GetTempPath(), $"claude-wow-ses-{DateTime.UtcNow.Ticks}.ps1");
        byte[] bytes = new UTF8Encoding(false).GetBytes(script);
        File.WriteAllBytes(file, bytes);
        try
        {
            string hash = Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
            string boot = $"$b=[IO.File]::ReadAllBytes({Q(file)});"
                + "$h=-join([Security.Cryptography.SHA256]::Create().ComputeHash($b)|ForEach-Object{$_.ToString('x2')});"
                + $"if($h -ne {Q(hash)}){{exit 30}};"
                + "&([ScriptBlock]::Create([Text.Encoding]::UTF8.GetString($b)))";
            string encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(boot));
            var psi = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"),
                "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + encoded)
            {
                UseShellExecute = true,
                Verb = "runas",
                WindowStyle = ProcessWindowStyle.Hidden,
            };
            Process p;
            try
            {
                p = Process.Start(psi);
            }
            catch (Win32Exception e) when (e.NativeErrorCode == 1223)
            {
                throw new OperationCanceledException(Dil.T("Yönetici izni verilmedi.", "Administrator permission was not given."));
            }
            p.WaitForExit();
            if (p.ExitCode != 0)
                throw new InvalidOperationException(Dil.T("Kurulum başarısız: ", "Setup failed: ") + ElevatedError(p.ExitCode));
        }
        finally
        {
            try { File.Delete(file); } catch { }
        }
    }

    public static void InstallVoice()
    {
        string dll = Yollar.BundledVoiceDll;
        if (!File.Exists(dll)) throw new FileNotFoundException(Dil.T("Ses motoru uygulamanın yanında yok: ", "The voice engine is missing next to the app: ") + dll);
        string sha = Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(dll)));
        RunElevated(InstallScript(dll, sha));
    }

    public static void UninstallVoice() => RunElevated(UninstallScript());

    // ---- Windows açılışı ------------------------------------------------------

    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string RunValue = "ClaudeWowKoprusu";

    public static bool AutoStart
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            return key?.GetValue(RunValue) is string;
        }
        set
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) key.SetValue(RunValue, $"\"{Environment.ProcessPath}\" --tray");
            else key.DeleteValue(RunValue, false);
        }
    }
}
