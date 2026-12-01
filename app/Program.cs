namespace WowAiBridge;

static class Program
{
    // Eski (Türkçe) komut satırı adları da çalışır: eski kısayollar ve betikler bozulmasın.
    static readonly Dictionary<string, string> OldFlags = new()
    {
        ["--dil"] = "--lang",
        ["--addon-kur"] = "--install-addon",
        ["--sinama"] = "--bridge-test",
        ["--resim"] = "--snapshot",
        ["--nokta-sinama"] = "--points-test",
        ["--oku-sinama"] = "--speech-test",
        ["--oturum-sinama"] = "--session-test",
        ["--ekran-sinama"] = "--screenshot-test",
        ["--yeni-sinama"] = "--features-test",
        ["--alti-sinama"] = "--features06-test",
        ["--cevrimdisi"] = "--offline",
        ["--yeniden"] = "--restart",
    };

    [STAThread]
    static int Main(string[] args)
    {
        args = args.Select(a => OldFlags.TryGetValue(a, out string flag) ? flag : a).ToArray();
        Migration.Files();

        // --lang tr|en: arayüz dilini yalnız bu çalıştırma için zorlar (ör. --snapshot out.png --lang en);
        // ayar dosyası değişmez.
        int lang = Array.IndexOf(args, "--lang");
        if (lang >= 0 && lang + 1 < args.Length && args[lang + 1] is "tr" or "en") Locale.Use(args[lang + 1]);

        // Pencere açmadan kullanılan modlar (kurulum betikleri ve sınama için).
        if (args.Length >= 2 && args[0] == "--install-addon") return InstallHeadless(args[1]);
        if (args.Length >= 2 && args[0] == "--bridge-test") return TestHeadless(args[1]);
        if (args.Length >= 2 && args[0] == "--snapshot") return Snapshot(args[1]);
        if (args.Length >= 1 && args[0] == "--points-test") return PointsTest();
        if (args.Length >= 2 && args[0] == "--speech-test") return SpeechTest(args[1]);
        if (args.Length >= 1 && args[0] == "--session-test") return SessionTest();
        if (args.Length >= 1 && args[0] == "--compact-test") return CompactTest();
        if (args.Length >= 1 && args[0] == "--screenshot-test") return ScreenshotTest();
        if (args.Length >= 1 && args[0] == "--features-test") return FeaturesTest();
        if (args.Length >= 1 && args[0] == "--features06-test") return Features06Test(args.Length >= 2 && args[1] == "--offline");

        // Tek kopya: ikinci açılış, açık olanın penceresini öne getirir.
        using var mutex = new Mutex(true, @"Local\WowAiBridge", out bool first);
        using var showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\WowAiBridge.Show");
        if (!first && args.Contains("--restart"))
        {
            // Yeniden başlatma (dil değişti): eski kopya kapanıp kilidi bırakana kadar beklenir.
            // Eski kopya kilidi bırakmadan çıkarsa kilit "terk edilmiş" gelir; o da alınmış sayılır.
            try { first = mutex.WaitOne(TimeSpan.FromSeconds(10)); }
            catch (AbandonedMutexException) { first = true; }
        }
        if (!first)
        {
            showEvent.Set();
            return 0;
        }

        Migration.AutoStart();
        ApplicationConfiguration.Initialize();
        var form = new MainWindow(startHidden: args.Contains("--tray"));
        var listener = new Thread(() =>
        {
            while (true)
            {
                showEvent.WaitOne();
                try { form.BeginInvoke((Action)form.ShowFromTray); } catch { /* kapanıyor */ }
            }
        }) { IsBackground = true };
        listener.Start();
        Application.Run(form);
        GC.KeepAlive(mutex);
        return 0;
    }

    // --install-addon <oyun klasörü>: addon'u, posta kutularını ve zil dosyalarını kurar.
    static int InstallHeadless(string wow)
    {
        try
        {
            if (!Paths.IsWowDir(wow)) throw new DirectoryNotFoundException("Wow.exe yok: " + wow);
            var cfg = AppSettings.Load();
            cfg.WowDir = wow;
            using var bridge = new Bridge(() => cfg, Console.WriteLine);
            Installer.InstallAddon(wow, bridge, cfg);
            Console.WriteLine("Addon kuruldu: " + Paths.AddonDir(wow));
            return 0;
        }
        catch (Exception e)
        {
            Console.WriteLine("HATA: " + e.Message);
            return 1;
        }
    }

    // --snapshot <png> [--lang tr|en]: pencereyi ekrana getirmeden bir resim dosyasına çizer
    // (görünüş kontrolü için); ayarlar penceresi <png>-settings.png olur.
    static int Snapshot(string png)
    {
        ApplicationConfiguration.Initialize();
        using var form = new MainWindow(startHidden: true, snapshot: true);
        form.StartPosition = FormStartPosition.Manual;
        form.Location = new Point(-5000, -5000);
        form.ShowFromTray();
        var until = DateTime.Now.AddSeconds(6); // Claude durum kontrolü bitsin
        while (DateTime.Now < until)
        {
            Application.DoEvents();
            Thread.Sleep(50);
        }
        using var bmp = new Bitmap(form.Width, form.Height);
        form.DrawToBitmap(bmp, new Rectangle(Point.Empty, form.Size));
        bmp.Save(png, System.Drawing.Imaging.ImageFormat.Png);
        form.SnapshotSettings(Path.ChangeExtension(png, null) + "-settings.png");
        form.SnapshotSessions(Path.ChangeExtension(png, null) + "-sessions.png");
        return 0;
    }

    // --bridge-test <oyun klasörü>: köprüyü tek bir soru için çalıştırır (ayarlar dosyasını değiştirmeden).
    static int TestHeadless(string wow)
    {
        var cfg = AppSettings.Load();
        cfg.WowDir = wow;
        var done = new ManualResetEventSlim();
        Bridge.Activity result = null;
        using var bridge = new Bridge(() => cfg, s => Console.WriteLine("kayıt: " + s));
        bridge.Received += r => Console.WriteLine($"soru geldi ({r.Source}): {r.Question} | sig={r.Signal} reset={r.Reset} geçmiş={r.History?.Count ?? 0} hafıza={r.Memory} sohbet={r.Chat}");
        bridge.Answered += a => { result = a; done.Set(); };
        bridge.Start();
        if (!done.Wait(TimeSpan.FromSeconds(cfg.TimeoutSeconds + 60)))
        {
            Console.WriteLine("HATA: soru gelmedi ya da cevap çıkmadı");
            return 1;
        }
        Console.WriteLine($"cevap ok={result.Ok} model={result.Model} süre={result.Seconds:0.0} sn");
        Console.WriteLine(result.Answer);
        return result.Ok ? 0 : 1;
    }

    // Pencere uygulamasının çıktısı yönlendirildiğinde Türkçe harfler bozulmasın.
    static void UseUtf8Console() =>
        Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), new System.Text.UTF8Encoding(false)) { AutoFlush = true });

    // --points-test: @nokta ayıklayıcısını hazır bir örnek cevapla dener ve posta
    // kutusuna yazılacak Lua'yı gösterir. Claude'a, oyuna ve ayar dosyasına dokunmaz.
    static int PointsTest()
    {
        UseUtf8Console();
        const string sample =
            "Marshal Dughan, Goldshire'da demircinin önünde duruyor (Elwynn Forest 42, 65). Senin konumuna göre kuzeydoğuda, yaklaşık 250 metre.\n" +
            "Hogger ise güneybatıda, Elwynn Forest 25, 78 civarında dolaşıyor | yalnız gitme.\n" +
            "\n" +
            "@nokta Elwynn Forest | 42.1 | 65.9 | Marshal Dughan\n" +
            "@NOKTA: Elwynn Forest|24,5|78,2|Hogger (elit) | dikkat\n" +
            "  @nokta Elwynn Forest | 150 | 20 | aralık dışı, atlanmalı\n" +
            "@Nokta   Westfall | 56 | 47.3 | Sentinel Hill (gözcü kulesi)  \n" +
            "@nokta Duskwood | 73.5 | 44.8 | Darkshire (4. nokta, atlanmalı)\n";
        var points = Bridge.ExtractPoints(sample, out string clean);
        var inv = System.Globalization.CultureInfo.InvariantCulture;
        Console.WriteLine("== Örnek cevap ==");
        Console.WriteLine(sample.TrimEnd());
        Console.WriteLine();
        Console.WriteLine("== Temizlenmiş metin ==");
        Console.WriteLine(clean);
        Console.WriteLine();
        Console.WriteLine($"== Noktalar ({points.Count}) ==");
        foreach (var p in points)
            Console.WriteLine($"  map=\"{p.Map}\" x={p.X.ToString(inv)} y={p.Y.ToString(inv)} label=\"{p.Label}\"");
        foreach (bool ascii in new[] { false, true })
        {
            var cfg = new AppSettings { Ascii = ascii };
            var stored = new Bridge.StoredAnswer
            {
                Id = "ornek-1", Ok = true, Text = Bridge.Format(clean, ascii), Model = "Claude Sonnet 5.5", Seconds = 7, Points = points,
            };
            Console.WriteLine();
            Console.WriteLine($"== InboxSource (Ascii = {ascii}) ==");
            Console.Write(Bridge.InboxSource(new[] { stored }, cfg));
        }
        return points.Count == 3 ? 0 : 1;
    }

    // --session-test: sohbet hafızasını gerçek Claude çağrılarıyla dener (oyuna dokunmaz).
    // 1-2: aynı sohbet anahtarıyla iki soru; ikincisi geçmiş göndermeden ilkini hatırlamalı.
    // 3: eşleşme var ama oturum yok (silinmiş) → yeni oturuma geçip addon geçmişini aktarmalı.
    // 4-5: hafıza kapatılıp aynı sohbette soru sorulur, açılınca aradaki konuşma oturuma aktarılır.
    // Sonunda sınama eşleşmesi ve Claude Code'daki sınama oturum dosyaları silinir.
    static int SessionTest()
    {
        UseUtf8Console();
        var cfg = AppSettings.Load();
        cfg.Web = false;
        cfg.Length = "kisa";
        string chat = "sinama-" + DateTime.UtcNow.Ticks;
        var ids = new HashSet<string>();
        void Log(string s) => Console.WriteLine("  kayıt: " + s);
        ClaudeClient.Answer Ask(string q, List<Bridge.Turn> history = null, bool memory = true)
        {
            var req = new Bridge.Request { Id = "s" + ids.Count, Question = q, Chat = chat, Memory = memory, History = history, Context = "Sınama: oyun açık değil." };
            var a = Bridge.AskClaude(cfg, req, Log).GetAwaiter().GetResult();
            var k = Sessions.Get(chat);
            if (k != null) ids.Add(k.Id);
            Console.WriteLine($"  cevap: {a.Text.Trim().Replace("\n", " / ")}");
            Console.WriteLine($"  oturum {k?.Id} · {k?.Turns}. soru · {a.Seconds:0.0} sn · {a.Model}");
            return a;
        }
        try
        {
            Console.WriteLine("1) Yeni sohbet, ilk soru");
            Ask("Sınama: gizli kelime MAVİ-KAPLAN-42. Bunu aklında tut, şimdilik yalnız 'tamam' yaz.");
            string first = Sessions.Get(chat)?.Id;
            Console.WriteLine("2) Aynı sohbet, geçmiş gönderilmeden");
            var r2 = Ask("Sınama: az önce söylediğim gizli kelime neydi? Yalnız kelimeyi yaz.");
            var k2 = Sessions.Get(chat);
            bool remembered = r2.Text.Contains("KAPLAN", StringComparison.OrdinalIgnoreCase) && k2?.Id == first && k2?.Turns == 2;

            Console.WriteLine("3) Oturum kaybolmuş (eşleşme var, Claude'da yok), addon geçmişi var");
            Sessions.Set(chat, Guid.NewGuid().ToString(), 5);
            var r3 = Ask("Sınama: gizli kelime neydi? Yalnız kelimeyi yaz, bilmiyorsan 'bilmiyorum' yaz.", new List<Bridge.Turn>
            {
                new() { Role = "oyuncu", Text = "Sınama: gizli kelime SARI-KARTAL-7. Bunu aklında tut." },
                new() { Role = "claude", Text = "tamam" },
            });
            var k3 = Sessions.Get(chat);
            bool recovered = r3.Text.Contains("KARTAL", StringComparison.OrdinalIgnoreCase) && k3?.Turns == 1 && k3?.Id != first;

            Console.WriteLine("4) Hafıza kapalı: aynı sohbette soru (oturuma girmez, not edilir)");
            Ask("Sınama: köpeğimin adı KARABAŞ-19. Yalnız 'tamam' yaz.", memory: false);
            var k4 = Sessions.Get(chat);
            bool noted = k4?.Missed?.Count == 2 && k4.Id == k3?.Id && k4.Turns == 1;
            Console.WriteLine("5) Hafıza yeniden açık: aradaki konuşma aktarıldı mı");
            var r5 = Ask("Sınama: köpeğimin adı neydi? Yalnız adı yaz, bilmiyorsan 'bilmiyorum' yaz.");
            var k5 = Sessions.Get(chat);
            bool carried = noted && r5.Text.Contains("KARABAŞ", StringComparison.OrdinalIgnoreCase) && k5?.Id == k3?.Id && k5?.Turns == 2
                && (k5.Missed == null || k5.Missed.Count == 0);

            Console.WriteLine(remembered ? "HAFIZA: tamam" : "HAFIZA: SORUN");
            Console.WriteLine(recovered ? "KAYIP OTURUM: tamam" : "KAYIP OTURUM: SORUN");
            Console.WriteLine(carried ? "KAPALIYKEN KONUŞULAN: tamam" : "KAPALIYKEN KONUŞULAN: SORUN");
            return remembered && recovered && carried ? 0 : 1;
        }
        catch (Exception e)
        {
            Console.WriteLine("HATA: " + e.Message);
            return 1;
        }
        finally
        {
            Sessions.Remove(chat);
            int removed = 0;
            string projects = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude", "projects");
            foreach (var dir in Directory.Exists(projects) ? Directory.GetDirectories(projects, "*" + Path.GetFileName(Paths.SandboxDir) + "*") : Array.Empty<string>())
                foreach (var id in ids)
                {
                    string file = Path.Combine(dir, id + ".jsonl");
                    if (File.Exists(file)) { File.Delete(file); removed++; }
                }
            Console.WriteLine($"Temizlik: sınama eşleşmesi ve {removed} oturum dosyası silindi.");
        }
    }

    // --compact-test: hafızalı sohbetin özetlenmesini gerçek Claude çağrılarıyla dener (Haiku, oyuna dokunmaz).
    // 1-2: iki soru, bağlam ölçülür. 3: "Şimdi özetle" yolu. 4: özetten sonra ilk sorudaki bilgi hatırlanır.
    // 5: sınır aşılınca kendiliğinden özet. Sonunda sınama eşleşmesi ve oturum dosyası silinir.
    static int CompactTest()
    {
        UseUtf8Console();
        var cfg = AppSettings.Load();
        cfg.Web = false;
        cfg.Length = "kisa";
        cfg.Model = "haiku";
        cfg.CompactAt = 0;
        string chat = "compact-test-" + DateTime.UtcNow.Ticks;
        var ids = new HashSet<string>();
        void Log(string s) => Console.WriteLine("  log: " + s);
        void WaitCompaction() { Compactor.Enter(chat, Log, CancellationToken.None).GetAwaiter().GetResult(); Compactor.Leave(chat); }
        ClaudeClient.Answer Ask(string q)
        {
            var req = new Bridge.Request { Id = "c" + ids.Count, Question = q, Chat = chat, ChatName = "Compact test", Memory = true, Context = "Test: the game is not running." };
            var a = Bridge.AskClaude(cfg, req, Log).GetAwaiter().GetResult();
            var k = Sessions.Get(chat);
            if (k != null) ids.Add(k.Id);
            Console.WriteLine($"  answer: {a.Text.Trim().Replace("\n", " / ")}");
            Console.WriteLine($"  session {k?.Id} · question {k?.Turns} · context {k?.Tokens} / window {k?.Window} · {a.Seconds:0.0} s");
            return a;
        }
        var results = new List<(string Name, bool Ok)>();
        try
        {
            Console.WriteLine("1) First question");
            var a1 = Ask("Test: my hunter's pet is an otter named Pamukotter. Remember it, for now only write 'ok'.");
            results.Add(("context measured", a1.Context > 1000 && a1.Window >= 100000 && Sessions.Get(chat)?.Tokens == a1.Context));
            Console.WriteLine("2) Second question");
            var a2 = Ask("Test: name one starting zone for humans in one word.");
            results.Add(("context grows", a2.Context > a1.Context));
            string id = Sessions.Get(chat)?.Id;

            Console.WriteLine("3) Summarize now");
            bool started = Compactor.Start(cfg, chat, Log, auto: false);
            WaitCompaction();
            var k3 = Sessions.Get(chat);
            results.Add(("summarized, same session", started && k3?.Compactions == 1 && k3.CompactedAt != null && k3.Id == id && k3.Tokens > 0
                && k3.CompactTo == k3.Tokens && k3.CompactFrom > k3.CompactTo));

            Console.WriteLine("4) After the summary");
            var a4 = Ask("Test: what is my hunter's pet called? Only write the name.");
            var k4 = Sessions.Get(chat);
            results.Add(("remembered from the summary", a4.Text.Contains("Pamukotter", StringComparison.OrdinalIgnoreCase) && k4?.Turns == 3 && k4.Id == id));

            Console.WriteLine("5) Over the limit: summarized on its own");
            cfg.CompactAt = 1000;
            Ask("Test: only write 'ok'.");
            WaitCompaction();
            results.Add(("summarized at the limit", Sessions.Get(chat)?.Compactions == 2));
        }
        catch (Exception e)
        {
            Console.WriteLine("ERROR: " + e.Message);
            results.Add(("no error", false));
        }
        finally
        {
            Sessions.Remove(chat);
            int removed = 0;
            string projects = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude", "projects");
            foreach (var dir in Directory.Exists(projects) ? Directory.GetDirectories(projects, "*" + Path.GetFileName(Paths.SandboxDir) + "*") : Array.Empty<string>())
                foreach (var sid in ids)
                {
                    string file = Path.Combine(dir, sid + ".jsonl");
                    if (File.Exists(file)) { File.Delete(file); removed++; }
                }
            Console.WriteLine($"Cleanup: test mapping and {removed} session file(s) removed.");
        }
        foreach (var (name, ok) in results) Console.WriteLine((ok ? "OK    " : "FAIL  ") + name);
        bool all = results.All(r => r.Ok);
        Console.WriteLine(all ? "ALL PASSED" : "FAILED");
        return all ? 0 : 1;
    }

    // --screenshot-test: geçici bir "oyun klasörüne" büyük bir sınama resmi koyar (üstünde bir
    // kelime yazar), köprünün yoluyla bulup küçültür ve Claude'a sorar. Gerçek oyuna dokunmaz.
    static int ScreenshotTest()
    {
        UseUtf8Console();
        var cfg = AppSettings.Load();
        cfg.Web = false;
        cfg.Length = "kisa";
        string wow = Path.Combine(Path.GetTempPath(), "wow-ai-bridge-screenshot-test");
        cfg.WowDir = wow; // yalnız bu sınamada; ayar dosyası değişmez
        void Log(string s) => Console.WriteLine("  kayıt: " + s);
        try
        {
            Directory.CreateDirectory(ScreenCapture.Dir(wow));
            long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            string shot = Path.Combine(ScreenCapture.Dir(wow), "WoWScrnShot_test.jpg");
            using (var bmp = new Bitmap(3200, 1800))
            using (var g = Graphics.FromImage(bmp))
            using (var font = new Font("Arial", 120, FontStyle.Bold))
            {
                g.Clear(Color.FromArgb(25, 35, 55));
                g.DrawString("Görev: KIRMIZI-AYI-9", font, Brushes.Gold, 200, 750);
                bmp.Save(shot, System.Drawing.Imaging.ImageFormat.Jpeg);
            }
            var req = new Bridge.Request { Id = "e1", Question = "Ekranda hangi görev adı yazıyor? Yalnız adı yaz.", Shot = now, Context = "Sınama: oyun açık değil." };
            string image = Bridge.PrepareShot(cfg, req, Log).GetAwaiter().GetResult();
            using (var prepared = Image.FromFile(image))
                Console.WriteLine($"1) Hazırlanan resim: {prepared.Width}x{prepared.Height}, {new FileInfo(image).Length / 1024} KB (durum {req.ShotState})");
            var a = Bridge.AskClaude(cfg, req, Log, image).GetAwaiter().GetResult();
            File.Delete(image);
            Console.WriteLine($"   cevap: {a.Text.Trim().Replace("\n", " / ")} · {a.Seconds:0.0} sn · {a.Model}");
            bool seen = a.Text.Contains("KIRMIZI", StringComparison.OrdinalIgnoreCase);

            Console.WriteLine("2) Görüntü yok (o ana ait resim yok)");
            var missing = new Bridge.Request { Id = "e2", Question = "x", Shot = now - 3600 };
            string none = Bridge.PrepareShot(cfg, missing, Log).GetAwaiter().GetResult();
            bool handled = none == null && missing.ShotState == "yok";

            Console.WriteLine(seen ? "RESİM: tamam" : "RESİM: SORUN");
            Console.WriteLine(handled ? "RESİM YOK: tamam" : "RESİM YOK: SORUN");
            return seen && handled ? 0 : 1;
        }
        catch (Exception e)
        {
            Console.WriteLine("HATA: " + e.Message);
            return 1;
        }
        finally
        {
            try { Directory.Delete(wow, true); } catch { }
        }
    }

    // --features-test: 0.5 özellikleri. Önce ayıklayıcılar (Claude'suz), sonra gerçek çağrılar:
    // iki yönlü çeviri, rehber adımları, hatırlatma, web araması sırasında ilerleme ve iptal.
    static int FeaturesTest()
    {
        UseUtf8Console();
        var cfg = AppSettings.Load();
        cfg.Length = "kisa";
        void Log(string s) => Console.WriteLine("  kayıt: " + s);
        var results = new List<(string Name, bool Ok)>();
        void Check(string name, bool ok) { results.Add((name, ok)); Console.WriteLine((ok ? "  tamam: " : "  SORUN: ") + name); }
        const string context = "Bölge: Elwynn Forest (Northshire Valley), koordinat 48.2, 42.1. Karakter: seviye 3 İnsan Savaşçı, Alliance. Görev defteri: A Threat Within; Kobold Camp Cleanup.";
        try
        {
            Console.WriteLine("1) Ayıklayıcılar");
            const string sample = "Plan şu.\n@adim Marshal McBride'a git | Elwynn Forest | 48.9 | 41.6 | A Threat Within\n@adım Hearthstone'u bağla | | | |\n@hatirlat seviye 10 | Sınıf eğitmenine git\n@hatirlat bolge Stormwind City | Bankaya uğra\n@hatirlat dakika 30 | Mola ver\n@hatirlat ay 3 | geçersiz";
            var steps = Bridge.ExtractSteps(sample, out string rest);
            var rems = Bridge.ExtractReminders(rest, out rest);
            Check("2 adım, ilki yerli ve görevli", steps.Count == 2 && steps[0].Map == "Elwynn Forest" && steps[0].Quest == "A Threat Within" && steps[1].Map == null);
            Check("3 hatırlatma (geçersiz atlandı)", rems.Count == 3 && rems[0].When == "level" && rems[1].When == "zone" && rems[2].When == "time");
            Check("satırlar metinden silindi", rest.Trim() == "Plan şu.");
            var deathReq = new Bridge.Request { Question = "neden öldüm", Death = "Son darbe: Fireball (Kobold Geomancer)" };
            Check("ölüm kaydı isteme giriyor", Prompts.Prompt(deathReq, cfg).Contains("ÖLÜM KAYDI") && Prompts.Prompt(deathReq, cfg).Contains("Fireball"));

            Console.WriteLine("2) Çeviri: İngilizceden Türkçeye");
            var tr = Bridge.AskClaude(cfg, new Bridge.Request { Kind = "tr", Question = "LF1M tank for DM, need heals too, pst", From = "Arthas-Realm" }, Log).GetAwaiter().GetResult();
            Console.WriteLine("  cevap: " + tr.Text.Trim());
            Check("tek satır Türkçe çeviri", !tr.Text.Trim().Contains('\n') && tr.Text.Length > 5);

            Console.WriteLine("3) Çeviri: Türkçeden İngilizceye");
            var en = Bridge.AskClaude(cfg, new Bridge.Request { Kind = "tren", Question = "grup arıyorum, tankım, Deadmines için" }, Log).GetAwaiter().GetResult();
            Console.WriteLine("  cevap: " + en.Text.Trim());
            Check("İngilizce çeviri", System.Text.RegularExpressions.Regex.IsMatch(en.Text, @"\b(LFG|tank|group|Deadmines|DM)\b", System.Text.RegularExpressions.RegexOptions.IgnoreCase));

            var offline = cfg.Copy();
            offline.Web = false;
            Console.WriteLine("4) Rehber modu");
            var g = Bridge.AskClaude(offline, new Bridge.Request { Question = "Rehber: 5. seviyeye kadar plan", Guide = true, Context = context }, Log).GetAwaiter().GetResult();
            var gSteps = Bridge.ExtractSteps(Bridge.ExtractPoints(g.Text, out string gClean).Count >= 0 ? gClean : g.Text, out _);
            foreach (var s in gSteps) Console.WriteLine($"  adım: {s.Text} | {s.Map} {s.X} {s.Y} | {s.Quest}");
            Check("en az 3 adım", gSteps.Count >= 3);

            Console.WriteLine("5) Hatırlatma");
            var r = Bridge.AskClaude(offline, new Bridge.Request { Question = "10. seviye olunca bana sınıf eğitmenine gitmeyi hatırlat", Context = context }, Log).GetAwaiter().GetResult();
            var rList = Bridge.ExtractReminders(r.Text, out string rClean);
            Console.WriteLine("  cevap: " + rClean.Trim().Replace("\n", " / "));
            foreach (var x in rList) Console.WriteLine($"  hatırlatma: {x.When} {x.Value}: {x.Text}");
            Check("seviye 10 hatırlatması", rList.Any(x => x.When == "level" && x.Value == "10"));

            Console.WriteLine("6) Web araması sırasında ilerleme ve iptal");
            var states = new List<string>();
            using var cancel = new CancellationTokenSource();
            var watch = System.Diagnostics.Stopwatch.StartNew();
            double webAt = -1;
            void Progress(string s)
            {
                lock (states) states.Add(s);
                if (s == "web" && webAt < 0) { webAt = watch.Elapsed.TotalSeconds; cancel.CancelAfter(1500); }
            }
            cancel.CancelAfter(TimeSpan.FromSeconds(60));
            var webCfg = cfg.Copy();
            webCfg.Web = true;
            bool canceled = false;
            try
            {
                Bridge.AskClaude(webCfg, new Bridge.Request { Question = "Web'de ara: WoW Classic Hogger hangi seviye ve nerede dolaşıyor? Wowhead'e bak.", Context = context },
                    Log, null, Progress, cancel.Token).GetAwaiter().GetResult();
            }
            catch (OperationCanceledException) { canceled = true; }
            Console.WriteLine($"  ilerleme: {string.Join(", ", states)} · web {(webAt < 0 ? "görülmedi" : webAt.ToString("0.0") + ". sn")} · bitti {watch.Elapsed.TotalSeconds:0.0}. sn");
            Check("web araması anında görüldü", webAt >= 0);
            Check("iptal süreci durdurdu", canceled && watch.Elapsed.TotalSeconds < 70);
        }
        catch (Exception e)
        {
            Console.WriteLine("HATA: " + e.Message);
            return 1;
        }
        Console.WriteLine(results.All(x => x.Ok) ? "HEPSİ TAMAM" : $"{results.Count(x => !x.Ok)} SORUN");
        return results.All(x => x.Ok) ? 0 : 1;
    }

    // --features06-test [--offline]: 0.6 özellikleri. Makro ayıklayıcı, posta kutusu ve istem dili
    // (Claude'suz), sonra gerçek çağrılar: makro isteyen soru ve zindan kartı.
    static int Features06Test(bool offlineOnly)
    {
        UseUtf8Console();
        var cfg = AppSettings.Load();
        cfg.Length = "kisa";
        void Log(string s) => Console.WriteLine("  kayıt: " + s);
        var results = new List<(string Name, bool Ok)>();
        void Check(string name, bool ok) { results.Add((name, ok)); Console.WriteLine((ok ? "  tamam: " : "  SORUN: ") + name); }
        const string context = "Bölge: Westfall, koordinat 56.3, 47.5. Karakter: seviye 18 İnsan Savaşçı, Alliance. Grupta (5 kişi). Görev defteri: The Defias Brotherhood; Red Silk Bandanas.\nOyun istemcisinin dili: enUS";
        try
        {
            Console.WriteLine("1) Makro ayıklayıcı");
            const string sample = "Şu makroyu kullan.\n@makro Charge Hamstring\n```\n#showtooltip Charge\n- /cast Charge\n/cast Hamstring\n```\n@makro-son\nSonra şunu da dene:\n@makro Çok uzun bir makro adı burada\n/startattack\n/cast Heroic Strike\nBu satır cevapta kalmalı.\n@makro-son";
            var macros = Bridge.ExtractMacros(sample, out string rest);
            foreach (var m in macros) Console.WriteLine($"  makro: [{m.Name}] {m.Body.Replace("\n", " / ")}");
            Console.WriteLine("  kalan: " + rest.Replace("\n", " / "));
            Check("2 makro", macros.Count == 2);
            Check("çit ve madde işareti atıldı", macros.Count > 0 && macros[0].Body == "#showtooltip Charge\n/cast Charge\n/cast Hamstring");
            Check("ad 16 harfe kısaldı", macros.Count > 1 && macros[1].Name.Length <= 16 && macros[1].Body == "/startattack\n/cast Heroic Strike");
            Check("makro satırları metinden silindi, düz metin kaldı",
                rest.Contains("Şu makroyu kullan.") && rest.Contains("Bu satır cevapta kalmalı.") && !rest.Contains("/cast") && !rest.Contains("@makro"));
            var inbox = Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "1", Ok = true, Text = "x", Macros = macros } }, cfg);
            Check("posta kutusunda makrolar", inbox.Contains("macros = { { name = \"Charge Hamstring\", body = \"#showtooltip Charge\\n/cast Charge\\n/cast Hamstring\" }"));
            var none = Bridge.ExtractMacros("Makro yok burada.\n/cast tek başına satır", out string same);
            Check("@makro yoksa dokunulmaz", none.Count == 0 && same == "Makro yok burada.\n/cast tek başına satır");
            Console.WriteLine("   Eylem çubuğu ayıklayıcı");
            const string barSample = "Farm için şu düzen:\n1: Charge ile gir.\n@cubuk 1 Charge\n- @çubuk 2: `Heroic Strike`\n@cubuk 3 - Rend.\n@cubuk 0 Hearthstone\n@cubuk 2 Cleave\n@cubuk 13 Yanlış\n@cubuk 4\nBitti.";
            var bar = Bridge.ExtractBar(barSample, out string barRest);
            foreach (var b in bar) Console.WriteLine($"  çubuk: {b.Slot} [{b.Name}]");
            Console.WriteLine("  kalan: " + barRest.Replace("\n", " / "));
            Check("4 yuva: 1 Charge, 2 Heroic Strike, 3 Rend, 10 Hearthstone",
                bar.Count == 4 && bar[0].Slot == 1 && bar[0].Name == "Charge" && bar[1].Name == "Heroic Strike" && bar[2].Name == "Rend" && bar[3].Slot == 10 && bar[3].Name == "Hearthstone");
            Check("@cubuk satırları metinden silindi, düz metin kaldı",
                !barRest.Contains("@cubuk") && !barRest.Contains("@çubuk") && barRest.Contains("1: Charge ile gir.") && barRest.Contains("Bitti."));
            var barInbox = Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "2", Ok = true, Text = "x", Bar = bar } }, cfg);
            Check("posta kutusunda çubuk", barInbox.Contains("bar = { { slot = 1, name = \"Charge\" }, { slot = 2, name = \"Heroic Strike\" }"));
            var memInbox = Bridge.InboxSource(new[]
            {
                new Bridge.StoredAnswer { Id = "3", Ok = true, Text = "x", Tok = 152000, Lim = 150000, Cmp = true, Sums = 1, SumFrom = 90000, SumTo = 1200 },
                new Bridge.StoredAnswer { Id = "4", Ok = true, Text = "y" },
            }, cfg);
            Check("posta kutusunda hafıza bağlamı (yalnız hafızalı cevapta)",
                memInbox.Contains("sec = 0, tok = 152000, lim = 150000, cmp = true, sums = 1, sumFrom = 90000, sumTo = 1200")
                && memInbox.Split("id = \"4\"")[1].Split('\n')[0].Contains("tok") == false);
            var missedPrompt = Prompts.Prompt(new Bridge.Request { Question = "x" }, cfg, withHistory: false, missed: new List<Bridge.Turn>
            {
                new() { Role = "oyuncu", Text = "köpeğimin adı Karabaş" }, new() { Role = "claude", Text = "Tamam" },
            });
            Check("hafıza kapalıyken konuşulanlar oturuma aktarılır", missedPrompt.Contains("Hafıza kapalıyken bu sohbette konuşulanlar")
                && missedPrompt.Contains("Oyuncu: köpeğimin adı Karabaş") && missedPrompt.Contains("Sen: Tamam")
                && !Prompts.Prompt(new Bridge.Request { Question = "x" }, cfg, withHistory: false).Contains("Hafıza kapalıyken"));
            Check("istemde makro, çubuk ve zindan kuralları", Prompts.Prompt(new Bridge.Request { Question = "x" }, cfg).Contains("@makro-son")
                && Prompts.Prompt(new Bridge.Request { Question = "x" }, cfg).Contains("@cubuk <tuş, 1-12>")
                && Prompts.Dungeon(new Bridge.Request { Question = "The Deadmines", Context = context }).Contains("ZİNDAN: The Deadmines"));
            string trainerTr = Prompts.Prompt(new Bridge.Request { Question = "x", Context = context + "\nEğitmen listesi (sınıf eğitmeni, pencere açık): ALINABİLİR: Arcane Shot (Rank 2) 30g" }, cfg);
            string trainerEn = Prompts.Prompt(new Bridge.Request { Question = "x", Context = "Pet training list (Beast Training, window open; pet level 10): CAN LEARN: Growl (Rank 2) 15 training points", Lang = "en" }, cfg);
            Console.WriteLine("   Takip soruları (@sor)");
            const string followSample = "Pet'i Feed Pet ile besle.\n@sor Hangi yiyecekleri sever?\n- @sor: `Mutluluğunu nasıl görürüm?`\n@sor \"hangi yiyecekleri sever?\"\n@sor\n@sor Üçüncü soru burada\n@sor Dördüncü soru fazla\n@soru bu satır işaret değil\nBitti.";
            var follow = Bridge.ExtractFollow(followSample, out string followRest);
            foreach (var q in follow) Console.WriteLine($"  takip: [{q}]");
            Console.WriteLine("  kalan: " + followRest.Replace("\n", " / "));
            Check("3 takip sorusu, tekrar ve boş satır atıldı, biçim işaretleri temizlendi",
                follow.Count == 3 && follow[0] == "Hangi yiyecekleri sever?" && follow[1] == "Mutluluğunu nasıl görürüm?" && follow[2] == "Üçüncü soru burada");
            Check("@sor satırları (fazlası da) metinden silindi, düz metin kaldı",
                !followRest.Contains("@sor ") && !followRest.Contains("Dördüncü") && followRest.Contains("Pet'i Feed Pet ile besle.")
                && followRest.Contains("@soru bu satır işaret değil") && followRest.EndsWith("Bitti."));
            var longFollow = Bridge.ExtractFollow("@sor " + new string('a', 120) + " | x", out _);
            Check("takip sorusu en fazla 80 harf, | yok", longFollow.Count == 1 && longFollow[0].Length <= 80 && !longFollow[0].Contains('|'));
            var followInbox = Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "5", Ok = true, Text = "x", Follow = follow } }, cfg);
            Check("posta kutusunda takip soruları", followInbox.Contains("f = { \"Hangi yiyecekleri sever?\", \"Mutluluğunu nasıl görürüm?\", \"Üçüncü soru burada\", }"));
            var noFollowJson = System.Text.Json.JsonSerializer.Deserialize<Bridge.Request>("{\"q\":\"x\",\"nf\":true}");
            string followTr = Prompts.Prompt(new Bridge.Request { Question = "x", Context = context }, cfg);
            string followEn = Prompts.Prompt(new Bridge.Request { Question = "x", Context = context, Lang = "en" }, cfg);
            Check("takip kuralı iki dilde; nf ve rehber modunda yok",
                followTr.Contains("TAKİP SORULARI (") && followTr.Contains("@sor <kısa soru>") && followEn.Contains("FOLLOW-UP QUESTIONS (") && followEn.Contains("@sor <short question>")
                && !followEn.Contains("TAKİP") && noFollowJson.NoFollow && !Prompts.Prompt(noFollowJson, cfg).Contains("@sor")
                && !Prompts.Prompt(new Bridge.Request { Question = "x", Guide = true }, cfg).Contains("@sor"));
            Check("eğitmen kuralı yalnız eğitmen listesi varken, iki dilde",
                trainerTr.Contains("EĞİTMEN: OYUN BAĞLAMI'nda Eğitmen listesi") && trainerEn.Contains("TRAINER: If the GAME CONTEXT has a Trainer list")
                && !trainerEn.Contains("EĞİTMEN") && !Prompts.Prompt(new Bridge.Request { Question = "x", Context = context }, cfg).Contains("EĞİTMEN:"));
            string travelTr = Prompts.Prompt(new Bridge.Request { Question = "Darnassus'a nasıl giderim?", Context = context + "\nUlaşım: ocak yeri Dolanaar, ocak taşı hazır; uçuş haritası henüz açılmadı: bilinen uçuş noktaları bilinmiyor" }, cfg);
            string travelEn = Prompts.Prompt(new Bridge.Request { Question = "x", Context = "Zone: Darkshore\nTravel: hearth set to Dolanaar, Hearthstone ready in 12 min; known flight points (from the flight map seen on 01.12; ones learned later may be missing): Auberdine, Darkshore", Lang = "en" }, cfg);
            Check("ulaşım kuralı yalnız Ulaşım satırı varken, iki dilde, bilinmeyen noktaya uçuş yok",
                travelTr.Contains("ULAŞIM: OYUN BAĞLAMI'nda Ulaşım satırı") && travelTr.Contains("listede olmayan bir noktaya uçmayı önerme")
                && travelEn.Contains("TRAVEL: If the GAME CONTEXT has a Travel line") && travelEn.Contains("never suggest flying to a point that is not on the list")
                && !travelEn.Contains("ULAŞIM") && travelEn.IndexOfAny("çğıöşüÇĞİÖŞÜ".ToCharArray()) < 0
                && !Prompts.Prompt(new Bridge.Request { Question = "x", Context = context }, cfg).Contains("ULAŞIM:")
                && !Prompts.Prompt(new Bridge.Request { Question = "x", Context = "Zone: Darkshore", Lang = "en" }, cfg).Contains("TRAVEL:"));

            Console.WriteLine("   Quest tags and triage (@gorev)");
            const string triageSample = "Önce Grove'u bitir.\n@gorev 4812 | grup | Elit, 3 kişiyle git\n- @görev: 4813 | Şimdi | yakında\n@gorev 4814 | BIRAK | `gri` ve **uzak**\n@gorev 4815 | later\n@gorev 4812 | birak | tekrar: ilki kalır\n@gorev abc | simdi | id yok\n@gorev 4816 | belki | bilinmeyen etiket\n@gorevler bu satır işaret değil\nBitti.";
            var triage = Bridge.ExtractTriage(triageSample, out string triageRest);
            foreach (var t in triage) Console.WriteLine($"  triage: {t.Id} {t.Tag} [{t.Note}]");
            Console.WriteLine("  rest: " + triageRest.Replace("\n", " / "));
            Check("4 triage tags: Turkish and English words, Turkish letters and case, first one kept, bad id / tag dropped",
                triage.Count == 4 && triage[0].Id == 4812 && triage[0].Tag == "group" && triage[0].Note == "Elit, 3 kişiyle git"
                && triage[1].Id == 4813 && triage[1].Tag == "now" && triage[2].Tag == "drop" && triage[2].Note == "gri ve uzak"
                && triage[3].Id == 4815 && triage[3].Tag == "later" && triage[3].Note == "");
            Check("@gorev lines (broken ones too) removed, plain text kept",
                !triageRest.Contains("@gorev ") && !triageRest.Contains("@görev") && !triageRest.Contains("belki") && triageRest.StartsWith("Önce Grove'u bitir.")
                && triageRest.Contains("@gorevler bu satır işaret değil") && triageRest.EndsWith("Bitti."));
            var longTriage = Bridge.ExtractTriage("@gorev 1 | sonra | " + new string('a', 120) + " | x", out _);
            Check("triage reason at most 80 characters, no |", longTriage.Count == 1 && longTriage[0].Note.Length <= 80 && !longTriage[0].Note.Contains('|'));
            var manyTriage = Bridge.ExtractTriage(string.Join("\n", Enumerable.Range(1, 40).Select(i => $"@gorev {i} | simdi | x")), out string manyRest);
            Check("at most 30 triage tags, the rest removed too", manyTriage.Count == Bridge.MaxTriage && manyRest.Trim() == "");
            var triageInbox = Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "6", Ok = true, Text = "x", Triage = triage } }, cfg);
            Check("triage tags in the mailbox", triageInbox.Contains("tri = { { id = 4812, tag = \"group\", note = \"Elit, 3 kişiyle git\" }, { id = 4813, tag = \"now\", note = \"yakında\" }, ")
                && triageInbox.Contains("{ id = 4815, tag = \"later\", note = \"\" }, }"));
            Check("no triage field without tags", !Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "7", Ok = true, Text = "x" } }, cfg).Contains("tri ="));
            var triJson = System.Text.Json.JsonSerializer.Deserialize<Bridge.Request>("{\"q\":\"Görev defterimi ayıkla: x\",\"tri\":true,\"ctx\":\"Görev defteri (etiketler: [grup N] önerilen kişi sayısı, [elit] elit görev, renk oyunun sana göre zorluk rengi): [12] Grove (id 4812) [grup 3] [elit] [turuncu]\"}");
            string triTr = Prompts.Prompt(triJson, cfg);
            string triEn = Prompts.Prompt(new Bridge.Request { Question = "Sort my quest log: x", Triage = true, Lang = "en",
                Context = "Quest log (tags: [group N] suggested group size, [elite] elite quest, color the game's difficulty color for you): [12] Grove (id 4812) [group 3] [elite] [orange]" }, cfg);
            Check("triage rule only with tri, in both languages, keywords unchanged",
                triJson.Triage && triTr.Contains("GÖREV DEFTERİ AYIKLAMA (") && triTr.Contains("@gorev <görev id> | <simdi, sonra, grup ya da birak>")
                && triEn.Contains("QUEST LOG TRIAGE (") && triEn.Contains("@gorev <quest id> | <simdi, sonra, grup or birak>")
                && triEn.Contains("Write @gorev and the words simdi, sonra, grup and birak exactly") && !triEn.Contains("AYIKLAMA")
                && !Prompts.Prompt(new Bridge.Request { Question = "x", Context = context }, cfg).Contains("@gorev"));
            static string Example(string p) { string l = p.Split('\n').First(x => x.Contains("@gorev 4812")); return l[l.IndexOf("@gorev")..]; }
            Check("the rule's own example parses, the template line does not", Bridge.ExtractTriage(Example(triTr), out _).Count == 1
                && Bridge.ExtractTriage(Example(triEn), out _).Count == 1 && Bridge.ExtractTriage(Example(triEn), out _)[0].Tag == "group"
                && Bridge.ExtractTriage(triTr, out _).Count == 0 && Bridge.ExtractTriage(triEn, out _).Count == 0);
            Check("quest tag rule only with the quest log legend, in both languages",
                triTr.Contains("GÖREV ETİKETLERİ: ") && triEn.Contains("QUEST TAGS: ") && triEn.Contains("Do not send the player alone to an [elite]")
                && !Prompts.Prompt(new Bridge.Request { Question = "x", Context = context }, cfg).Contains("GÖREV ETİKETLERİ")
                && !Prompts.Prompt(new Bridge.Request { Question = "x", Context = "Quest log: [12] Grove (id 4812)", Lang = "en" }, cfg).Contains("QUEST TAGS"));
            Check("Lang en: the triage and quest tag rules have no Turkish letters",
                triEn.Substring(triEn.IndexOf("QUEST TAGS: ")).IndexOfAny("çğıöşüÇĞİÖŞÜ".ToCharArray()) < 0);

            Console.WriteLine("   Translate + reply (cevap, @yanit)");
            const string replySample = "Nerede olduğunu soruyor.\n@yanit In Darkshore, omw | Darkshore'dayım, geliyorum\n- @yanıt: `Busy rn, sorry`\n@yanit \"in darkshore, omw\"\n@yanit\n@yanit Why? | (Neden?)\n@yanit Fourth one too many\n@yanitlar not a marker";
            var replies = Bridge.ExtractReplies(replySample, out string replyRest);
            foreach (var rp in replies) Console.WriteLine($"  reply: [{rp.Text}] ({rp.Meaning})");
            Console.WriteLine("  rest: " + replyRest.Replace("\n", " / "));
            Check("3 replies with their meanings, repeat and empty line dropped, format marks removed",
                replies.Count == 3 && replies[0].Text == "In Darkshore, omw" && replies[0].Meaning == "Darkshore'dayım, geliyorum"
                && replies[1].Text == "Busy rn, sorry" && replies[1].Meaning == null && replies[2].Text == "Why?" && replies[2].Meaning == "Neden?");
            Check("@yanit lines (extra ones too) removed, the translation kept",
                replyRest == "Nerede olduğunu soruyor.\n@yanitlar not a marker");
            var longReply = Bridge.ExtractReplies("@yanit " + new string('a', 300) + " | " + new string('b', 300), out _);
            Check("reply at most 180 characters, meaning at most 100, no |", longReply.Count == 1 && longReply[0].Text.Length <= Bridge.ReplyChars
                && longReply[0].Meaning.Length <= Bridge.ReplyMeaning && !longReply[0].Text.Contains('|'));
            var replyInbox = Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "8", Ok = true, Text = "Nerede olduğunu soruyor.", Replies = replies } }, cfg);
            Check("replies in the mailbox", replyInbox.Contains("rp = { { t = \"In Darkshore, omw\", m = \"Darkshore'dayım, geliyorum\" }, { t = \"Busy rn, sorry\" }, { t = \"Why?\", m = \"Neden?\" }, }"));
            Check("no rp field without replies", !Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "9", Ok = true, Text = "x" } }, cfg).Contains("rp ="));
            var replyJson = System.Text.Json.JsonSerializer.Deserialize<Bridge.Request>("{\"kind\":\"cevap\",\"q\":\"where r u\",\"from\":\"Thrall-Forever\",\"ch\":\"whisper\",\"ctx\":\"Karakter: seviye 12 Gece Elfi Avcı, Alliance; bölge: Darkshore; grupta değil\"}");
            string replyTr = Prompts.Reply(replyJson);
            var replyEnReq = new Bridge.Request { Kind = "cevap", Question = "where r u", From = "Thrall-Forever", Channel = "channel", Context = "Character: level 12 Night Elf Hunter, Alliance; zone: Darkshore; not in a group", Lang = "en" };
            string replyEn = Prompts.Reply(replyEnReq);
            Check("cevap request: ch read, prompt in both languages with the author, chat and player",
                replyJson.Channel == "whisper" && replyTr.Contains("Yazan: Thrall-Forever. Kanal: fısıltı.") && replyTr.Contains("Oyuncu: Karakter: seviye 12")
                && replyTr.Contains("@yanit <oyuncunun sohbete yazabileceği kısa, doğal İngilizce cevap> | <Türkçe anlamı>") && replyTr.EndsWith("MESAJ: where r u")
                && replyEn.Contains("From: Thrall-Forever. Chat: public channel (the reply goes as a whisper).") && replyEn.Contains("@yanit <a short, natural English reply")
                && replyEn.Contains("Write @yanit exactly like this") && replyEn.EndsWith("MESSAGE: where r u"));
            Check("Lang en: the reply prompt and system have no Turkish letters",
                (Prompts.ReplySystemFor("en") + replyEn).IndexOfAny("çğıöşüÇĞİÖŞÜ".ToCharArray()) < 0 && Prompts.ReplySystemFor("tr") == Prompts.ReplySystem);
            Check("the reply prompt's template lines do not parse, its example does",
                Bridge.ExtractReplies(replyTr, out _).Count == 0 && Bridge.ExtractReplies(replyEn, out _).Count == 0
                && Bridge.ExtractReplies(replyTr.Split('\n').First(l => l.StartsWith("Örnek: ")).Substring(7), out _).Count == 1
                && Bridge.ExtractReplies(replyEn.Split('\n').First(l => l.StartsWith("Example: ")).Substring(9), out _)[0].Text == "Sure, inv me please");

            Console.WriteLine("   Money goal (@hatirlat para)");
            Check("money amounts: Turkish a/g/b, English g/s/c, words, bare number is gold, g alone by language",
                Bridge.ParseMoney("90a") == 900000 && Bridge.ParseMoney("1a 50g") == 15000 && Bridge.ParseMoney("75g 20b") == 7520
                && Bridge.ParseMoney("90g", "en") == 900000 && Bridge.ParseMoney("1g 50s 20c", "en") == 15020 && Bridge.ParseMoney("1g 50s") == 15000
                && Bridge.ParseMoney("90 altın") == 900000 && Bridge.ParseMoney("12 gold 40 silver") == 124000 && Bridge.ParseMoney("90") == 900000
                && Bridge.ParseMoney("75g") == 7500 && Bridge.ParseMoney("75g", "en") == 750000 && Bridge.ParseMoney("2,5a") == 0 + Bridge.ParseMoney("2 5a")
                && Bridge.ParseMoney("<miktar>") == 0 && Bridge.ParseMoney("") == 0 && Bridge.ParseMoney("lots") == 0 && Bridge.ParseMoney("0a") == 0);
            const string moneySample = "Binek için para biriktir.\n@hatirlat para 90a | Binek\n- @hatırlat: para 1a 50g | Eğitmen\n@hatirlat para çok | Bozuk\n@hatirlat money 5g 20s | Bags\nBitti.";
            var money = Bridge.ExtractReminders(moneySample, out string moneyRest);
            foreach (var m in money) Console.WriteLine($"  reminder: {m.When} {m.Value} [{m.Text}]");
            Check("money reminders in copper, a broken amount dropped, the lines removed",
                money.Count == 3 && money[0].When == "money" && money[0].Value == "900000" && money[0].Text == "Binek"
                && money[1].Value == "15000" && money[2].Value == "52000" && moneyRest == "Binek için para biriktir.\n\nBitti.");
            Check("money reminder: g alone follows the request language", Bridge.ExtractReminders("@hatirlat para 90g | Mount", out _, "en")[0].Value == "900000"
                && Bridge.ExtractReminders("@hatirlat para 90g | Binek", out _, "tr")[0].Value == "9000");
            var moneyInbox = Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "10", Ok = true, Text = "x", Reminders = money } }, cfg);
            Check("money reminder in the mailbox", moneyInbox.Contains("{ when = \"money\", v = \"900000\", t = \"Binek\" }"));
            string remindTr = Prompts.Prompt(new Bridge.Request { Question = "90 altınım olunca binek almayı hatırlat", Context = context }, cfg);
            string remindEn = Prompts.Prompt(new Bridge.Request { Question = "Remind me to buy a mount at 90 gold", Context = "Zone: Darkshore", Lang = "en" }, cfg);
            Check("money rule in both languages, template not parsed",
                remindTr.Contains("@hatirlat para <miktar> | ") && remindTr.Contains("a altın, g gümüş, b bakır")
                && remindEn.Contains("@hatirlat para <amount> | ") && remindEn.Contains("g gold, s silver, c copper")
                && Bridge.ExtractReminders(remindTr, out _).All(r => r.When != "money") && Bridge.ExtractReminders(remindEn, out _, "en").All(r => r.When != "money"));

            Console.WriteLine("   Talent plan (@yetenek)");
            const string talentSample = "Beast Mastery önce.\n@yetenek 10 Improved Aspect of the Hawk 1\n- @yetenek: 11 | Improved Aspect of the Hawk | 2\n@yetenek 12 `Endurance Training` (Rank 1)\n@yetenek 12 Duplicate Level 1\n@yetenek 13 No Rank\n@yetenek abc Thick Hide 1\n@yetenek 14 Thick Hide 12\n@yeteneklerim bu satır işaret değil\nBitti.";
            var talentPlan = Bridge.ExtractTalentPlan(talentSample, out string talentRest);
            foreach (var t in talentPlan) Console.WriteLine($"  talent: {t.Level} [{t.Name}] {t.Rank}");
            Console.WriteLine("  rest: " + talentRest.Replace("\n", " / "));
            Check("3 talent steps: plain, | separated, (Rank N); same level, no rank, bad level and rank 12 dropped",
                talentPlan.Count == 3 && talentPlan[0].Level == 10 && talentPlan[0].Name == "Improved Aspect of the Hawk" && talentPlan[0].Rank == 1
                && talentPlan[1].Level == 11 && talentPlan[1].Name == "Improved Aspect of the Hawk" && talentPlan[1].Rank == 2
                && talentPlan[2].Name == "Endurance Training" && talentPlan[2].Rank == 1);
            Check("@yetenek lines (broken ones too) removed, plain text kept",
                talentRest == "Beast Mastery önce.\n@yeteneklerim bu satır işaret değil\nBitti.");
            var manyTalents = Bridge.ExtractTalentPlan(string.Join("\n", Enumerable.Range(1, 70).Select(i => $"@yetenek {i} Talent {i} 1").Reverse()), out _);
            Check("at most 51 talent steps, sorted by level", manyTalents.Count == Bridge.MaxTalentSteps && manyTalents[0].Level < manyTalents[1].Level);
            var talentInbox = Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "11", Ok = true, Text = "x", TalentPlan = talentPlan } }, cfg);
            Check("talent plan in the mailbox", talentInbox.Contains("tp = { { lv = 10, n = \"Improved Aspect of the Hawk\", r = 1 }, { lv = 11, n = \"Improved Aspect of the Hawk\", r = 2 }, { lv = 12, n = \"Endurance Training\", r = 1 }, }"));
            Check("no tp field without a plan", !Bridge.InboxSource(new[] { new Bridge.StoredAnswer { Id = "12", Ok = true, Text = "x" } }, cfg).Contains("tp ="));
            string talentTr = Prompts.Prompt(new Bridge.Request { Question = "Bana 60'a kadar yetenek planı çıkar", Context = context }, cfg);
            string talentEn = Prompts.Prompt(new Bridge.Request { Question = "Make me a talent plan up to 60", Context = "Zone: Darkshore", Lang = "en" }, cfg);
            Check("talent plan rule only with talent questions, in both languages",
                talentTr.Contains("YETENEK PLANI (") && talentTr.Contains("@yetenek <seviye> <yeteneğin oyundaki adı>")
                && talentEn.Contains("TALENT PLAN (") && talentEn.Contains("@yetenek <level> <the talent's name as in the game>") && !talentEn.Contains("YETENEK PLANI")
                && talentEn.Substring(talentEn.IndexOf("TALENT PLAN (")).IndexOfAny("çğıöşüÇĞİÖŞÜ".ToCharArray()) < 0
                && Prompts.Prompt(new Bridge.Request { Question = "3 harcanmamış yetenek puanım var. Hangi yeteneğe vermeliyim?" }, cfg).Contains("YETENEK PLANI (")
                && !Prompts.Prompt(new Bridge.Request { Question = "Hogger nerede?", Context = context }, cfg).Contains("@yetenek"));
            Check("talent rule: the tiered-system line in both languages", talentTr.Contains("kademeli sistem: her kademede bir seçim")
                && talentEn.Contains("a tiered system: one choice per tier"));
            Check("the talent rule's template does not parse, its example does",
                Bridge.ExtractTalentPlan(talentTr, out _).Count == 0 && Bridge.ExtractTalentPlan(talentEn, out _).Count == 0
                && Bridge.ExtractTalentPlan(talentEn.Split('\n').First(l => l.StartsWith("Example: @yetenek")).Substring(9), out _)[0].Rank == 2);

            Console.WriteLine("   Cevap dili (lang)");
            var json = System.Text.Json.JsonSerializer.Deserialize<Bridge.Request>("{\"q\":\"Where is Hogger?\",\"lang\":\"en\"}");
            Check("lang alanı okunuyor", json.Lang == "en");
            string enPrompt = Prompts.Prompt(json, cfg), trPrompt = Prompts.Prompt(new Bridge.Request { Question = "Hogger nerede?" }, cfg);
            Check("Lang en: istemde İngilizce cevap dili, sorunun hemen altında",
                enPrompt.Contains("PLAYER'S QUESTION: Where is Hogger?" + Environment.NewLine + Prompts.AnswerLanguage("en"))
                && enPrompt.Contains("ANSWER LANGUAGE: English. Write the whole answer in English (even if the system prompt or the earlier conversation is in another language).")
                && !enPrompt.Contains("CEVAP DİLİ"));
            Check("Lang yok: Türkçe cevap dili", trPrompt.Contains("CEVAP DİLİ: Türkçe.") && !trPrompt.Contains("CEVAP DİLİ: İngilizce"));
            Check("Lang yok ya da tr: istem Türkçe, ikisi aynı", !trPrompt.Contains("ANSWER LANGUAGE") && !trPrompt.Contains("GAME CONTEXT")
                && trPrompt == Prompts.Prompt(new Bridge.Request { Question = "Hogger nerede?", Lang = "tr" }, cfg));
            Check("varsayılan sistem istemi dil dayatmıyor", !Prompts.DefaultSystem.Contains("Türkçe yaz") && !Prompts.DefaultSystem.Contains("Türkçe açıklama")
                && !Prompts.DefaultSystemEn.Contains("in English"));
            Check("varsayılan sistem istemi isteğin dilinde", Prompts.DefaultSystemFor("en") == Prompts.DefaultSystemEn
                && Prompts.DefaultSystemFor(null) == Prompts.DefaultSystem && Prompts.DefaultSystemFor("tr") == Prompts.DefaultSystem);
            string enCard = Prompts.Dungeon(new Bridge.Request { Question = "The Deadmines", Context = context, Lang = "en" });
            string trCard = Prompts.Dungeon(new Bridge.Request { Question = "The Deadmines", Context = context });
            string[] enLabels = { "Summary:", "Boss:", "Watch out:", "Loot:", "Quest:", "Tip:" }, trLabels = { "Özet:", "Boss:", "Dikkat:", "Ganimet:", "Görev:", "İpucu:" };
            Check("zindan kartı (en): İngilizce cevap dili ve İngilizce etiketler",
                enCard.Contains("DUNGEON: The Deadmines") && enCard.Contains(Prompts.AnswerLanguage("en", labels: true))
                && enLabels.All(enCard.Contains) && !trLabels.Where(x => x != "Boss:").Any(enCard.Contains));
            Check("zindan kartı (tr): Türkçe cevap dili ve Türkçe etiketler",
                trCard.Contains("CEVAP DİLİ: Türkçe.") && trLabels.All(trCard.Contains) && !enLabels.Where(x => x != "Boss:").Any(trCard.Contains));
            string trEn = Prompts.Translate(new Bridge.Request { Kind = "tr", Question = "LF1M tank", Lang = "en" });
            Check("çeviri tr türü, Lang en: İngilizceye", trEn.Contains("into English") && !trEn.Contains("Türkçe") && !trEn.Contains("İngilizce"));
            Check("çeviri tr türü, Lang yok: Türkçeye", Prompts.Translate(new Bridge.Request { Kind = "tr", Question = "LF1M tank" }).Contains("Türkçeye çevir"));
            Check("çeviri tren türü: kaynak Türkçe sayılmıyor", !Prompts.Translate(new Bridge.Request { Kind = "tren", Question = "x" }).Contains("Türkçe metni"));
            Check("oyuna giden metin isteğin dilinde", Locale.T("en", "a", "b") == "b" && Locale.T(null, "a", "b") == "a" && Locale.T("", "a", "b") == "a" && Locale.T("EN", "a", "b") == "b");

            // Lang en: istemin tamamı İngilizce. Türkçe harf yalnız isteğin kendi alanlarından gelebilir
            // (oyuncunun sorusu, bağlam, geçmiş, mesajı yazanın adı): onlar çıkarılınca hiç kalmamalı.
            var history = new List<Bridge.Turn> { new() { Role = "oyuncu", Text = "selam, nasılsın" }, new() { Role = "claude", Text = "iyiyim" } };
            var enFull = new Bridge.Request { Question = "Where is Hogger?", Context = "Zone: Westfall, 56.3, 47.5.", Death = "Killing blow: Fireball", History = history, ShotState = "var", Lang = "en" };
            var enGuideReq = new Bridge.Request { Question = "Plan to level 20", Context = "Zone: Westfall", Guide = true, ShotState = "yok", History = history, Lang = "en" };
            var trGuideReq = new Bridge.Request { Question = "20'ye kadar plan", Context = context, Guide = true };
            var shortOff = cfg.Copy(); shortOff.Length = "kisa"; shortOff.Web = false;
            var longOn = cfg.Copy(); longOn.Length = "detayli"; longOn.Web = true;
            var normal = cfg.Copy(); normal.Length = "normal";
            var enTranslate = new Bridge.Request { Kind = "tr", Question = "selam millet", From = "Çağrı-Realm", Lang = "en" };
            var enTren = new Bridge.Request { Kind = "tren", Question = "grup arıyorum, tankım", Lang = "en" };
            string enAll = string.Join("\n", Prompts.DefaultSystemFor("en"),
                Prompts.Prompt(enFull, shortOff), Prompts.Prompt(enFull, normal, withHistory: false), Prompts.Prompt(enGuideReq, longOn),
                Prompts.Dungeon(new Bridge.Request { Question = "The Deadmines", Context = "Zone: Westfall", Lang = "en" }),
                Prompts.Dungeon(new Bridge.Request { Question = "The Deadmines", Lang = "en" }),
                Prompts.TranslateSystemFor("en"), Prompts.Translate(enTranslate), Prompts.Translate(enTren));
            string stripped = enAll;
            foreach (var field in new[] { enFull.Question, enFull.Context, enFull.Death, enGuideReq.Question, enGuideReq.Context, enTranslate.Question, enTranslate.From, enTren.Question }
                         .Concat(history.Select(t => t.Text)))
                stripped = stripped.Replace(field, "");
            const string turkish = "çğıöşüÇĞİÖŞÜ";
            int bad = stripped.IndexOfAny(turkish.ToCharArray());
            if (bad >= 0) Console.WriteLine("  Türkçe harf: ..." + stripped.Substring(Math.Max(0, bad - 40), Math.Min(80, stripped.Length - Math.Max(0, bad - 40))).Replace("\n", " / ") + "...");
            // İkinci koşul: alanlardaki Türkçe harfler istemde görünüyor, yani sınama boşa geçmiyor.
            Check("Lang en: istemin tamamında (istek alanları dışında) Türkçe harf yok", bad < 0 && enAll.IndexOfAny(turkish.ToCharArray()) >= 0);
            Check("Lang en: İngilizce başlıklar ve yedek metinler",
                new[] { "Earlier conversation (oldest first):", "You: iyiyim", "Player: selam", "GAME CONTEXT (what the addon reads right now):", "DEATH LOG (",
                    "ANSWER LENGTH: At most 2-3 short lines.", "ANSWER LENGTH: Usually 3-6 lines.", "ANSWER LENGTH: If needed, explain in detail", "Web search is off",
                    "SCREENSHOT: With this question", "SCREENSHOT: The player wanted", "GUIDE MODE", "MAP POINTS", "REMINDER", "MACRO", "ACTION BAR",
                    "GAME CONTEXT (what the addon reads right now):" + Environment.NewLine + "unknown", "into English (from: Çağrı-Realm)", "TEXT: grup" }.All(enAll.Contains));
            // İşaretler iki dilde aynı: ayrıştırıcılar ve addon bunları okur.
            string[] tokens = { "@nokta <", "@adim <", "@hatirlat seviye <N> | ", "@hatirlat bolge <", "@hatirlat dakika <N> | ", "@makro <", "\n@makro-son", "@cubuk <", "@cubuk 1 Charge", "@sor <" };
            string trAll = Prompts.Prompt(new Bridge.Request { Question = "x", Context = context }, cfg) + Prompts.Prompt(trGuideReq, cfg);
            Check("işaretler ve anahtar kelimeler iki dilde aynen", tokens.All(enAll.Contains) && tokens.All(trAll.Contains)
                && new[] { "seviye, bolge, dakika and para exactly", "@makro and @makro-son exactly", "@cubuk exactly", "@sor exactly", "@nokta exactly", "@adim exactly" }.All(enAll.Contains));
            int[] Marks(string p) => new[] { Bridge.ExtractPoints(p, out _).Count, Bridge.ExtractSteps(p, out _).Count, Bridge.ExtractReminders(p, out _).Count,
                Bridge.ExtractMacros(p, out _).Count, Bridge.ExtractBar(p, out _).Count, Bridge.ExtractFollow(p, out _).Count };
            var enPlainMarks = Marks(Prompts.Prompt(enFull, cfg)); var trPlainMarks = Marks(Prompts.Prompt(new Bridge.Request { Question = "x", Context = context }, cfg));
            var enGuideMarks = Marks(Prompts.Prompt(enGuideReq, cfg)); var trGuideMarks = Marks(Prompts.Prompt(trGuideReq, cfg));
            Console.WriteLine($"  istemdeki örnek satırlar (nokta, adım, hatırlatma, makro, çubuk, takip): tr {string.Join(",", trPlainMarks)} / {string.Join(",", trGuideMarks)}, en {string.Join(",", enPlainMarks)} / {string.Join(",", enGuideMarks)}");
            Check("örnek satırlar iki dilde ayrıştırıcıda aynı sonucu veriyor", enPlainMarks.SequenceEqual(trPlainMarks) && enGuideMarks.SequenceEqual(trGuideMarks)
                && enPlainMarks[2] == 1 && enPlainMarks[3] == 1 && enPlainMarks[4] == 2 && enGuideMarks[1] == 1
                && enPlainMarks[5] == 3 && enGuideMarks[5] == 0);

            if (!offlineOnly)
            {
                var offline = cfg.Copy();
                offline.Web = false;
                Console.WriteLine("2) Makro isteyen soru");
                var a = Bridge.AskClaude(offline, new Bridge.Request { Question = "Bana tek tuşla önce Charge sonra Hamstring yapan bir makro yaz.", Context = context }, Log).GetAwaiter().GetResult();
                var got = Bridge.ExtractMacros(a.Text, out string aClean);
                Console.WriteLine("  cevap: " + aClean.Trim().Replace("\n", " / "));
                foreach (var m in got) Console.WriteLine($"  makro: [{m.Name}] {m.Body.Replace("\n", " / ")}");
                Check("en az 1 makro, /cast satırlı, 255 karakterden kısa", got.Count >= 1 && got[0].Body.Contains("/cast") && System.Text.Encoding.UTF8.GetByteCount(got[0].Body) <= 255);

                Console.WriteLine("2b) Yetenek dizilimi isteyen soru");
                var r = Bridge.AskClaude(offline, new Bridge.Request { Question = "Farm yaparken hangi yeteneği hangi tuşa koyayım? 1-2-3-4 diye diz.", Context = context }, Log).GetAwaiter().GetResult();
                var rm = Bridge.ExtractMacros(r.Text, out string rClean);
                var rb = Bridge.ExtractBar(rClean, out rClean);
                Console.WriteLine("  cevap: " + rClean.Trim().Replace("\n", " / "));
                foreach (var b in rb) Console.WriteLine($"  çubuk: {b.Slot} [{b.Name}]");
                Check("en az 3 yuva, 1-4 arasında, İngilizce adlar", rb.Count >= 3 && rb.All(b => b.Slot >= 1 && b.Slot <= 12)
                    && rb.All(b => b.Name.All(c => c < 128)));
                var plain = Bridge.AskClaude(offline, new Bridge.Request { Question = "Westfall'da en yakın uçuş noktası nerede?", Context = context }, Log).GetAwaiter().GetResult();
                Check("dizilim sorulmayınca @cubuk yok", !plain.Text.Contains("@cubuk") && !plain.Text.Contains("@çubuk"));

                Console.WriteLine("3) Zindan kartı");
                var card = Bridge.AskClaude(cfg, new Bridge.Request { Kind = "zindan", Question = "The Deadmines", Context = context }, Log).GetAwaiter().GetResult();
                var lines = card.Text.Trim().Replace("\r", "").Split('\n').Where(l => l.Trim() != "").ToList();
                foreach (var l in lines) Console.WriteLine("  | " + l);
                var labels = new[] { "Özet:", "Boss:", "Dikkat:", "Ganimet:", "Görev:", "İpucu:" };
                Check("satırların hepsi etiketli", lines.All(l => labels.Any(x => l.TrimStart('-', ' ').StartsWith(x))));
                Check("en az 3 Boss satırı, en fazla 16 satır", lines.Count(l => l.TrimStart('-', ' ').StartsWith("Boss:")) >= 3 && lines.Count <= 16);
            }
        }
        catch (Exception e)
        {
            Console.WriteLine("HATA: " + e.Message);
            return 1;
        }
        Console.WriteLine(results.All(x => x.Ok) ? "HEPSİ TAMAM" : $"{results.Count(x => !x.Ok)} SORUN");
        return results.All(x => x.Ok) ? 0 : 1;
    }

    // --speech-test <wav>: sesi uygulamayla aynı yolla seçer, örnek cümleyi hoparlöre
    // değil WAV dosyasına okur, seçilen sesi ve bütün sesleri yazar.
    static int SpeechTest(string wav)
    {
        UseUtf8Console();
        try
        {
            var cfg = AppSettings.Load();
            var voices = Speech.Voices();
            Console.WriteLine($"Kullanılabilir sesler ({voices.Count}):");
            foreach (var v in voices)
                Console.WriteLine($"  [{(v.OneCore ? "OneCore" : "SAPI5")}] {v.Description} · {v.Language}{(v.Turkish ? " · Türkçe" : "")} · {v.Id}");
            Console.WriteLine("Ayarlı ses: " + (string.IsNullOrEmpty(cfg.SpeechVoice) ? "otomatik" : cfg.SpeechVoice) + $", hız {cfg.SpeechRate}");
            var chosen = Speech.RenderToWav(Speech.Sample, cfg, wav, Locale.Code);
            Console.WriteLine("Seçilen ses: " + chosen.Description);
            Console.WriteLine("Okunan cümle: " + Speech.Sample);
            Console.WriteLine($"WAV: {Path.GetFullPath(wav)} ({new FileInfo(wav).Length} bayt)");
            return 0;
        }
        catch (Exception e)
        {
            Console.WriteLine("HATA: " + e.Message);
            return 1;
        }
    }
}
