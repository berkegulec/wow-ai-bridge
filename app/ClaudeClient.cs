using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace WowAiBridge;

// Claude Code'u (claude.exe) bulur, giriş durumunu sorar ve soruları sorar.
// Claude aboneliğiyle çalışır; API anahtarı gerekmez.
class ClaudeClient
{
    // Context: oturumlu çağrıda son model çağrısının gördüğü bağlam (token; sistem istemi + konuşma + cevap),
    // Window: modelin bağlam penceresi. Oturumsuz çağrıda ikisi de 0.
    public record Answer(bool Ok, string Text, string Model, double Seconds, string SessionId = null, int Context = 0, int Window = 0);

    // /compact sonucu: özetten önceki ve sonraki bağlam (token).
    public record Compaction(int Before, int After, double Seconds, string SessionId);

    // --resume ile istenen oturum Claude Code'un klasöründe yok (silinmiş ya da süresi dolmuş).
    public class SessionMissingException : Exception
    {
        public SessionMissingException(string message) : base(message) { }
    }
    public record Status(string Path, string Version, bool LoggedIn, string Method, string Error);

    public static string Find(string configured)
    {
        var candidates = new List<string>();
        if (!string.IsNullOrWhiteSpace(configured)) candidates.Add(configured);
        foreach (var dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries))
        {
            candidates.Add(Path.Combine(dir.Trim(), "claude.exe"));
            candidates.Add(Path.Combine(dir.Trim(), "claude.cmd"));
        }
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        candidates.Add(Path.Combine(home, ".local", "bin", "claude.exe"));
        candidates.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "npm", "claude.cmd"));
        candidates.AddRange(DesktopAppCopies());
        return candidates.FirstOrDefault(p => { try { return File.Exists(p); } catch { return false; } });
    }

    // Claude masaüstü uygulamasının kendi kopyası: %LOCALAPPDATA%\Claude-Data\<profil>\claude-code\<sürüm>\<hash>\claude.exe
    static IEnumerable<string> DesktopAppCopies()
    {
        var found = new List<(Version, string)>();
        try
        {
            string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Claude-Data");
            foreach (var profile in Directory.Exists(root) ? Directory.GetDirectories(root) : Array.Empty<string>())
            {
                string cc = Path.Combine(profile, "claude-code");
                if (!Directory.Exists(cc)) continue;
                foreach (var verDir in Directory.GetDirectories(cc))
                {
                    if (!Version.TryParse(Path.GetFileName(verDir), out var v)) continue;
                    foreach (var hash in Directory.GetDirectories(verDir))
                    {
                        string exe = Path.Combine(hash, "claude.exe");
                        if (File.Exists(exe)) found.Add((v, exe));
                    }
                }
            }
        }
        catch { /* yok */ }
        return found.OrderByDescending(f => f.Item1).Select(f => f.Item2);
    }

    static ProcessStartInfo StartInfo(string bin, IEnumerable<string> args)
    {
        ProcessStartInfo psi;
        if (bin.EndsWith(".cmd", StringComparison.OrdinalIgnoreCase))
        {
            psi = new ProcessStartInfo("cmd.exe");
            psi.ArgumentList.Add("/d");
            psi.ArgumentList.Add("/c");
            psi.ArgumentList.Add(bin);
        }
        else
        {
            psi = new ProcessStartInfo(bin);
        }
        foreach (var a in args) psi.ArgumentList.Add(a);
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardInput = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.StandardInputEncoding = new UTF8Encoding(false);
        psi.StandardOutputEncoding = Encoding.UTF8;
        psi.StandardErrorEncoding = Encoding.UTF8;
        Directory.CreateDirectory(Paths.SandboxDir);
        psi.WorkingDirectory = Paths.SandboxDir;
        // Uygulama bir Claude Code oturumunun içinden açıldıysa iç içe çalışabilsin.
        psi.Environment.Remove("CLAUDECODE");
        return psi;
    }

    // onLine: çıktının her satırı geldiği anda (stream-json ilerlemesi için).
    // cancel: oyundan iptal; süreç öldürülür, OperationCanceledException fırlar.
    // lang: süre dolunca oyuna gidecek hata metninin dili.
    static async Task<(int Code, string Out, string Err)> Run(string bin, IEnumerable<string> args, string input, int timeoutSeconds,
        Action<string> onLine = null, CancellationToken cancel = default, string lang = null)
    {
        using var p = Process.Start(StartInfo(bin, args));
        await p.StandardInput.WriteAsync(input ?? "");
        p.StandardInput.Close();
        var output = new StringBuilder();
        var outTask = Task.Run(async () =>
        {
            string line;
            while ((line = await p.StandardOutput.ReadLineAsync()) != null)
            {
                output.Append(line).Append('\n');
                if (onLine != null) try { onLine(line); } catch { }
            }
        });
        var errTask = p.StandardError.ReadToEndAsync();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(timeoutSeconds));
        using var either = CancellationTokenSource.CreateLinkedTokenSource(timeout.Token, cancel);
        try
        {
            await p.WaitForExitAsync(either.Token);
        }
        catch (OperationCanceledException)
        {
            try { p.Kill(true); } catch { }
            if (cancel.IsCancellationRequested) throw new OperationCanceledException(Locale.T(lang, "İptal edildi.", "Canceled."), cancel);
            throw new TimeoutException(Locale.T(lang, $"Claude {timeoutSeconds} saniye içinde cevap vermedi.", $"Claude did not answer within {timeoutSeconds} seconds."));
        }
        await outTask;
        return (p.ExitCode, output.ToString(), await errTask);
    }

    static readonly Regex ToolUse = new(@"""type""\s*:\s*""tool_use""", RegexOptions.CultureInvariant);
    static readonly Regex WebTool = new(@"""name""\s*:\s*""Web(Search|Fetch)""", RegexOptions.CultureInvariant);
    static readonly Regex ToolResult = new(@"""type""\s*:\s*""tool_result""", RegexOptions.CultureInvariant);

    // stream-json satırından ilerleme: "web" (web'de arıyor), "tool", "think" (yeniden düşünüyor).
    static string ProgressOf(string line)
    {
        if (ToolUse.IsMatch(line)) return WebTool.IsMatch(line) ? "web" : "tool";
        if (ToolResult.IsMatch(line)) return "think";
        return null;
    }

    // Hafızası açık sohbetin oturumunun kopyasını görünür bir pencerede Claude Code'da açar.
    // --fork-session: kopya yeni bir kimlik alır, oyundaki sohbet kendi oturumunda sürer.
    public static void OpenSession(AppSettings cfg, string sessionId)
    {
        if (!Guid.TryParse(sessionId, out var id)) throw new ArgumentException(Locale.T("geçersiz oturum kimliği", "invalid session id"));
        string bin = Find(cfg.ClaudePath) ?? throw new InvalidOperationException(Locale.T("Claude Code bulunamadı.", "Claude Code was not found."));
        Directory.CreateDirectory(Paths.SandboxDir);
        var psi = new ProcessStartInfo("cmd.exe")
        {
            Arguments = $"/k \"\"{bin}\" --resume {id} --fork-session\"",
            WorkingDirectory = Paths.SandboxDir, // oturum bu klasöre kayıtlı
            UseShellExecute = false,
            CreateNoWindow = false,
        };
        psi.Environment.Remove("CLAUDECODE");
        Process.Start(psi);
    }

    public static async Task<Status> GetStatus(string configured)
    {
        string bin = Find(configured);
        if (bin == null) return new Status(null, null, false, null, Locale.T("Claude Code bulunamadı.", "Claude Code was not found."));
        string version = null;
        try
        {
            var v = await Run(bin, new[] { "--version" }, "", 30);
            version = Regex.Match(v.Out, @"\d+\.\d+\.\d+").Value;
        }
        catch { }
        try
        {
            var r = await Run(bin, new[] { "auth", "status", "--json" }, "", 30);
            using var doc = JsonDocument.Parse(r.Out);
            var root = doc.RootElement;
            bool loggedIn = root.TryGetProperty("loggedIn", out var li) && li.ValueKind == JsonValueKind.True;
            string method = root.TryGetProperty("authMethod", out var am) && am.ValueKind == JsonValueKind.String ? am.GetString() : null;
            return new Status(bin, version, loggedIn, method, null);
        }
        catch (Exception e)
        {
            return new Status(bin, version, false, null, Locale.T("Giriş durumu okunamadı: ", "Could not read the login status: ") + e.Message);
        }
    }

    // Görünür bir konsolda Claude girişini açar (tarayıcıyı da açar).
    public static void OpenLogin(string bin)
    {
        Process.Start(new ProcessStartInfo("cmd.exe", $"/k \"\"{bin}\" auth login --claudeai\"") { UseShellExecute = true });
    }

    // Anthropic'in resmî kurulum betiği, görünür bir PowerShell penceresinde.
    public static void OpenInstall()
    {
        Process.Start(new ProcessStartInfo("powershell.exe",
            "-NoProfile -ExecutionPolicy Bypass -NoExit -Command \"irm https://claude.ai/install.ps1 | iex\"") { UseShellExecute = true });
    }

    // claude -p, düz bir sohbet modeli gibi: kendi sistem istemimiz (Claude Code'un
    // büyük istemi yerine), araç yok (isteğe bağlı yalnız web araması), MCP yok,
    // kullanıcı ayarları/CLAUDE.md yok.
    // sessionId null: tek seferlik çağrı, oturum kaydı yok. Değilse gerçek bir Claude
    // Code oturumu: resume=false o kimlikle yenisini açar, true o oturumdan devam eder.
    // imagePath: soruyla gidecek resim (ekran görüntüsü). Resim varsa mesaj stream-json
    // biçiminde gider (metin + base64 resim tek kullanıcı mesajında), cevap da öyle döner.
    // Çıktı her zaman stream-json: satırlar geldikçe ilerleme (web araması) görülür,
    // sonuç sondaki {"type":"result"} satırındadır.
    // lang: hata metinlerinin dili ("tr"/"en", boşsa Türkçe). Bu metinler cevap yerine oyunda
    // görünür, o yüzden uygulamanın değil isteğin dilindedir.
    public static async Task<Answer> Ask(AppSettings cfg, string systemPrompt, string prompt, string sessionId = null, bool resume = false,
        string imagePath = null, Action<string> progress = null, CancellationToken cancel = default, string lang = null)
    {
        string bin = Find(cfg.ClaudePath) ?? throw new InvalidOperationException(Locale.T(lang,
            "Claude Code bulunamadı. Uygulamada Claude Code satırındaki Kur düğmesine bas.",
            "Claude Code was not found. Install it from the Claude Code row in the WoW AI Bridge app."));
        Directory.CreateDirectory(Paths.SandboxDir);
        string systemFile = Path.Combine(Paths.SandboxDir, $"system-{Environment.ProcessId}-{DateTime.UtcNow.Ticks}.txt");
        File.WriteAllText(systemFile, systemPrompt, new UTF8Encoding(false));
        var args = new List<string> { "-p", "--output-format", "stream-json", "--verbose" };
        if (imagePath != null)
            args.AddRange(new[] { "--input-format", "stream-json" });
        args.AddRange(new[] { "--system-prompt-file", systemFile });
        if (sessionId == null)
            args.Add("--no-session-persistence");
        else
            args.AddRange(new[] { resume ? "--resume" : "--session-id", sessionId });
        if (cfg.Web)
            args.AddRange(new[] { "--tools", "WebSearch,WebFetch", "--allowedTools", "WebSearch,WebFetch" });
        else
            args.AddRange(new[] { "--tools", "" });
        args.AddRange(new[] { "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands" });
        if (!string.IsNullOrEmpty(cfg.Model)) args.AddRange(new[] { "--model", cfg.Model });

        var sw = Stopwatch.StartNew();
        (int Code, string Out, string Err) r;
        try
        {
            Action<string> onLine = progress == null ? null : line =>
            {
                string state = ProgressOf(line);
                if (state != null) progress(state);
            };
            r = await Run(bin, args, imagePath == null ? prompt : ImageMessage(prompt, imagePath), cfg.TimeoutSeconds, onLine, cancel, lang);
        }
        finally
        {
            try { File.Delete(systemFile); } catch { }
        }
        double seconds = sw.Elapsed.TotalSeconds;

        if (resume && Regex.IsMatch(r.Err + " " + r.Out, @"No conversation found", RegexOptions.IgnoreCase))
            throw new SessionMissingException("Claude oturumu bulunamadı: " + sessionId);

        JsonDocument doc;
        try
        {
            doc = JsonDocument.Parse(ResultLine(r.Out));
        }
        catch
        {
            string detail = (r.Err + " " + r.Out).Trim();
            if (detail.Length > 300) detail = detail[..300];
            throw new InvalidOperationException(Locale.T(lang, $"Claude beklenmedik bir çıktı verdi (kod {r.Code}): {detail}",
                $"Claude gave unexpected output (code {r.Code}): {detail}"));
        }
        using (doc)
        {
            var root = doc.RootElement;
            string result = root.TryGetProperty("result", out var res) && res.ValueKind == JsonValueKind.String ? res.GetString() : "";
            bool isError = root.TryGetProperty("is_error", out var ie) && ie.ValueKind == JsonValueKind.True;
            if (isError)
            {
                if (Regex.IsMatch(result ?? "", @"not logged in|/login|please (sign|log) in", RegexOptions.IgnoreCase))
                    throw new InvalidOperationException(Locale.T(lang,
                        "Claude'a giriş yapılmamış: uygulamada Claude Code satırındaki Giriş yap düğmesine bas.",
                        "Not logged in to Claude: log in from the Claude Code row in the WoW AI Bridge app."));
                throw new InvalidOperationException(Locale.T(lang, "Claude hata verdi: ", "Claude returned an error: ") + result);
            }
            string model = null;
            if (root.TryGetProperty("modelUsage", out var mu) && mu.ValueKind == JsonValueKind.Object)
                model = mu.EnumerateObject().Select(p => p.Name).FirstOrDefault();
            string session = root.TryGetProperty("session_id", out var si) && si.ValueKind == JsonValueKind.String ? si.GetString() : null;
            var (context, window) = sessionId != null ? ContextOf(root, r.Out) : (0, 0);
            return new Answer(true, result ?? "", PrettyModel(model), seconds, session, context, window);
        }
    }

    // Oturumu Claude Code'un /compact komutuyla özetler: eski konuşmanın yerine kısa bir özet geçer,
    // oturum kimliği aynı kalır, sonraki sorular --resume ile özetin üstünden devam eder.
    // Ask'taki bayraklarla aynı, yalnız --disable-slash-commands yok (komut çalışsın) ve soru yerine "/compact".
    // Sistem istemi de aynı ki "önce" boyu sorulardaki bağlamla aynı ölçülsün.
    public static async Task<Compaction> Compact(AppSettings cfg, string systemPrompt, string sessionId, CancellationToken cancel = default)
    {
        string bin = Find(cfg.ClaudePath) ?? throw new InvalidOperationException(Locale.T("Claude Code bulunamadı.", "Claude Code was not found."));
        Directory.CreateDirectory(Paths.SandboxDir);
        string systemFile = Path.Combine(Paths.SandboxDir, $"system-{Environment.ProcessId}-{DateTime.UtcNow.Ticks}.txt");
        File.WriteAllText(systemFile, systemPrompt, new UTF8Encoding(false));
        var args = new List<string>
        {
            "-p", "/compact", "--output-format", "stream-json", "--verbose", "--system-prompt-file", systemFile,
            "--resume", sessionId, "--tools", "", "--strict-mcp-config", "--setting-sources", "",
        };
        if (!string.IsNullOrEmpty(cfg.Model)) args.AddRange(new[] { "--model", cfg.Model });
        var sw = Stopwatch.StartNew();
        (int Code, string Out, string Err) r;
        try
        {
            r = await Run(bin, args, "", Math.Max(cfg.TimeoutSeconds, 300), cancel: cancel);
        }
        finally
        {
            try { File.Delete(systemFile); } catch { }
        }
        if (Regex.IsMatch(r.Err + " " + r.Out, @"No conversation found", RegexOptions.IgnoreCase))
            throw new SessionMissingException("Claude oturumu bulunamadı: " + sessionId);

        int before = 0, after = -1;
        string session = sessionId, failed = null;
        foreach (var line in r.Out.Split('\n'))
        {
            string l = line.Trim();
            if (!l.StartsWith('{') || !l.Contains("compact")) continue;
            try
            {
                using var d = JsonDocument.Parse(l);
                var o = d.RootElement;
                string subtype = o.TryGetProperty("subtype", out var st) && st.ValueKind == JsonValueKind.String ? st.GetString() : null;
                if (subtype == "compact_boundary" && o.TryGetProperty("compact_metadata", out var meta) && meta.ValueKind == JsonValueKind.Object)
                {
                    if (meta.TryGetProperty("pre_tokens", out var pre) && pre.TryGetInt32(out int b)) before = b;
                    after = meta.TryGetProperty("post_tokens", out var post) && post.TryGetInt32(out int a) ? a : 0;
                    if (o.TryGetProperty("session_id", out var si) && si.ValueKind == JsonValueKind.String) session = si.GetString();
                }
                else if (o.TryGetProperty("compact_result", out var cr) && cr.ValueKind == JsonValueKind.String && cr.GetString() != "success")
                    failed = cr.GetString();
            }
            catch { }
        }
        if (after < 0)
        {
            string detail = failed;
            try
            {
                using var doc = JsonDocument.Parse(ResultLine(r.Out));
                if (doc.RootElement.TryGetProperty("result", out var res) && res.ValueKind == JsonValueKind.String && res.GetString().Length > 0)
                    detail = res.GetString();
            }
            catch { detail ??= (r.Err + " " + r.Out).Trim(); }
            detail ??= Locale.T($"kod {r.Code}", $"code {r.Code}");
            if (detail.Length > 300) detail = detail[..300];
            throw new InvalidOperationException(Locale.T("özet çıkmadı: ", "no summary came out: ") + detail);
        }
        return new Compaction(before, after, sw.Elapsed.TotalSeconds, session);
    }

    // Son model çağrısının bağlamı: result satırındaki usage.iterations her çağrıyı ayrı verir (web aramasında
    // birden çok), toplam usage hepsini topladığı için sonuncusu alınır; yoksa son assistant satırının usage'ı.
    // Pencere: modelUsage.<model>.contextWindow.
    static (int Context, int Window) ContextOf(JsonElement root, string output)
    {
        int window = 0;
        if (root.TryGetProperty("modelUsage", out var mu) && mu.ValueKind == JsonValueKind.Object)
            foreach (var m in mu.EnumerateObject())
                if (m.Value.ValueKind == JsonValueKind.Object && m.Value.TryGetProperty("contextWindow", out var cw) && cw.TryGetInt32(out int w))
                    window = Math.Max(window, w);
        int context = 0;
        if (root.TryGetProperty("usage", out var u) && u.ValueKind == JsonValueKind.Object
            && u.TryGetProperty("iterations", out var it) && it.ValueKind == JsonValueKind.Array && it.GetArrayLength() > 0)
            context = Tokens(it[it.GetArrayLength() - 1]);
        if (context == 0)
            foreach (var line in (output ?? "").Split('\n').Reverse())
            {
                string l = line.Trim();
                if (!l.StartsWith("{\"type\":\"assistant\"", StringComparison.Ordinal)) continue;
                try
                {
                    using var d = JsonDocument.Parse(l);
                    if (d.RootElement.TryGetProperty("message", out var msg) && msg.TryGetProperty("usage", out var mu2) && mu2.ValueKind == JsonValueKind.Object)
                        context = Tokens(mu2);
                }
                catch { }
                if (context > 0) break;
            }
        return (context, window);
    }

    // Claude Code'un kendi oturum dosyasından son bağlam: uygulama bağlamı ölçmeden önce açılmış oturumlar için.
    // Dosya hangi proje klasöründeyse orada bulunur (--resume de öyle bulur); yalnız sonu okunur.
    // Son olay bir özetse özetin boyu döner.
    public static int StoredContext(string sessionId)
    {
        if (!Guid.TryParse(sessionId, out _)) return 0;
        try
        {
            string projects = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude", "projects");
            string file = Directory.Exists(projects)
                ? Directory.EnumerateDirectories(projects).Select(d => Path.Combine(d, sessionId + ".jsonl")).FirstOrDefault(File.Exists)
                : null;
            if (file == null) return 0;
            string tail;
            using (var f = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                long start = Math.Max(0, f.Length - 1024 * 1024);
                f.Seek(start, SeekOrigin.Begin);
                using var reader = new StreamReader(f, Encoding.UTF8);
                tail = reader.ReadToEnd();
            }
            foreach (var line in tail.Split('\n').Reverse())
            {
                string l = line.Trim();
                if (!l.StartsWith('{')) continue;
                bool assistant = l.Contains("\"assistant\"") && l.Contains("\"usage\"");
                bool boundary = l.Contains("compact_boundary");
                if (!assistant && !boundary) continue;
                try
                {
                    using var d = JsonDocument.Parse(l);
                    var o = d.RootElement;
                    if (boundary && o.TryGetProperty("compactMetadata", out var meta) && meta.TryGetProperty("postTokens", out var post) && post.TryGetInt32(out int p))
                        return p;
                    if (o.TryGetProperty("type", out var t) && t.ValueKind == JsonValueKind.String && t.GetString() == "assistant"
                        && o.TryGetProperty("message", out var msg) && msg.ValueKind == JsonValueKind.Object && msg.TryGetProperty("usage", out var u))
                    {
                        int n = Tokens(u);
                        if (n > 0) return n;
                    }
                }
                catch { /* yarım satır (okumanın başı) */ }
            }
        }
        catch { }
        return 0;
    }

    static int Tokens(JsonElement usage)
    {
        if (usage.ValueKind != JsonValueKind.Object) return 0;
        long n = 0;
        foreach (var name in new[] { "input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens", "output_tokens" })
            if (usage.TryGetProperty(name, out var v) && v.TryGetInt64(out long x)) n += x;
        return (int)Math.Min(n, int.MaxValue);
    }

    // stream-json girdisi: resim + metin tek bir kullanıcı mesajında.
    static string ImageMessage(string text, string imagePath)
    {
        string media = imagePath.EndsWith(".png", StringComparison.OrdinalIgnoreCase) ? "image/png" : "image/jpeg";
        var message = new
        {
            type = "user",
            message = new
            {
                role = "user",
                content = new object[]
                {
                    new { type = "image", source = new { type = "base64", media_type = media, data = Convert.ToBase64String(File.ReadAllBytes(imagePath)) } },
                    new { type = "text", text },
                },
            },
        };
        return JsonSerializer.Serialize(message) + "\n";
    }

    // stream-json çıktısının sonundaki {"type":"result", ...} satırı (json çıktısıyla aynı alanlar).
    static string ResultLine(string output)
    {
        foreach (var line in (output ?? "").Split('\n').Reverse())
        {
            string l = line.Trim();
            if (!l.StartsWith('{')) continue;
            try
            {
                using var d = JsonDocument.Parse(l);
                if (d.RootElement.TryGetProperty("type", out var t) && t.ValueKind == JsonValueKind.String && t.GetString() == "result") return l;
            }
            catch { }
        }
        return output; // ayrıştırılamaz: çağıran ayrıntıyı hataya yazar
    }

    // "claude-sonnet-5-5" -> "Claude Sonnet 5.5"
    public static string PrettyModel(string id)
    {
        var m = Regex.Match(id ?? "", @"^claude-([a-z]+)-(\d+)-(\d+)");
        if (!m.Success) return id ?? "Claude";
        string name = m.Groups[1].Value;
        return $"Claude {char.ToUpper(name[0])}{name[1..]} {m.Groups[2].Value}.{m.Groups[3].Value}";
    }
}
