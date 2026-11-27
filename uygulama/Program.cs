namespace ClaudeWowKoprusu;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        // --dil tr|en: arayüz dilini yalnız bu çalıştırma için zorlar (ör. --resim out.png --dil en);
        // ayar dosyası değişmez.
        int dil = Array.IndexOf(args, "--dil");
        if (dil >= 0 && dil + 1 < args.Length && args[dil + 1] is "tr" or "en") Dil.Use(args[dil + 1]);

        // Pencere açmadan kullanılan modlar (kurulum betikleri ve sınama için).
        if (args.Length >= 2 && args[0] == "--addon-kur") return InstallHeadless(args[1]);
        if (args.Length >= 2 && args[0] == "--sinama") return TestHeadless(args[1]);
        if (args.Length >= 2 && args[0] == "--resim") return Snapshot(args[1]);
        if (args.Length >= 1 && args[0] == "--nokta-sinama") return PointsTest();
        if (args.Length >= 2 && args[0] == "--oku-sinama") return SpeechTest(args[1]);
        if (args.Length >= 1 && args[0] == "--oturum-sinama") return SessionTest();
        if (args.Length >= 1 && args[0] == "--ekran-sinama") return ScreenshotTest();
        if (args.Length >= 1 && args[0] == "--yeni-sinama") return FeaturesTest();
        if (args.Length >= 1 && args[0] == "--alti-sinama") return Features06Test(args.Length >= 2 && args[1] == "--cevrimdisi");

        // Tek kopya: ikinci açılış, açık olanın penceresini öne getirir.
        using var mutex = new Mutex(true, @"Local\ClaudeWowKoprusu", out bool first);
        using var showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\ClaudeWowKoprusu.Goster");
        if (!first && args.Contains("--yeniden"))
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

        ApplicationConfiguration.Initialize();
        var form = new AnaPencere(startHidden: args.Contains("--tray"));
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

    // --addon-kur <oyun klasörü>: addon'u, posta kutularını ve zil dosyalarını kurar.
    static int InstallHeadless(string wow)
    {
        try
        {
            if (!Yollar.IsWowDir(wow)) throw new DirectoryNotFoundException("Wow.exe yok: " + wow);
            var cfg = Ayarlar.Load();
            cfg.WowDir = wow;
            using var kopru = new Kopru(() => cfg, Console.WriteLine);
            Kurulum.InstallAddon(wow, kopru, cfg);
            Console.WriteLine("Addon kuruldu: " + Yollar.AddonDir(wow));
            return 0;
        }
        catch (Exception e)
        {
            Console.WriteLine("HATA: " + e.Message);
            return 1;
        }
    }

    // --resim <png> [--dil tr|en]: pencereyi ekrana getirmeden bir resim dosyasına çizer
    // (görünüş kontrolü için); ayarlar penceresi <png>-ayarlar.png olur.
    static int Snapshot(string png)
    {
        ApplicationConfiguration.Initialize();
        using var form = new AnaPencere(startHidden: true, snapshot: true);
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
        form.SnapshotSettings(Path.ChangeExtension(png, null) + "-ayarlar.png");
        return 0;
    }

    // --sinama <oyun klasörü>: köprüyü tek bir soru için çalıştırır (ayarlar dosyasını değiştirmeden).
    static int TestHeadless(string wow)
    {
        var cfg = Ayarlar.Load();
        cfg.WowDir = wow;
        var done = new ManualResetEventSlim();
        Kopru.Activity result = null;
        using var kopru = new Kopru(() => cfg, s => Console.WriteLine("kayıt: " + s));
        kopru.Received += r => Console.WriteLine($"soru geldi ({r.Source}): {r.Question} | sig={r.Signal} reset={r.Reset} geçmiş={r.History?.Count ?? 0} hafıza={r.Memory} sohbet={r.Chat}");
        kopru.Answered += a => { result = a; done.Set(); };
        kopru.Start();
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

    // --nokta-sinama: @nokta ayıklayıcısını hazır bir örnek cevapla dener ve posta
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
        var points = Kopru.ExtractPoints(sample, out string clean);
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
            var cfg = new Ayarlar { Ascii = ascii };
            var stored = new Kopru.StoredAnswer
            {
                Id = "ornek-1", Ok = true, Text = Kopru.Format(clean, ascii), Model = "Claude Sonnet 5.5", Seconds = 7, Points = points,
            };
            Console.WriteLine();
            Console.WriteLine($"== InboxSource (Ascii = {ascii}) ==");
            Console.Write(Kopru.InboxSource(new[] { stored }, cfg));
        }
        return points.Count == 3 ? 0 : 1;
    }

    // --oturum-sinama: sohbet hafızasını gerçek Claude çağrılarıyla dener (oyuna dokunmaz).
    // 1-2: aynı sohbet anahtarıyla iki soru; ikincisi geçmiş göndermeden ilkini hatırlamalı.
    // 3: eşleşme var ama oturum yok (silinmiş) → yeni oturuma geçip addon geçmişini aktarmalı.
    // Sonunda sınama eşleşmesi ve Claude Code'daki sınama oturum dosyaları silinir.
    static int SessionTest()
    {
        UseUtf8Console();
        var cfg = Ayarlar.Load();
        cfg.Web = false;
        cfg.Length = "kisa";
        string chat = "sinama-" + DateTime.UtcNow.Ticks;
        var ids = new HashSet<string>();
        void Log(string s) => Console.WriteLine("  kayıt: " + s);
        ClaudeIstemci.Answer Ask(string q, List<Kopru.Turn> history = null)
        {
            var req = new Kopru.Request { Id = "s" + ids.Count, Question = q, Chat = chat, Memory = true, History = history, Context = "Sınama: oyun açık değil." };
            var a = Kopru.AskClaude(cfg, req, Log).GetAwaiter().GetResult();
            var k = Oturumlar.Get(chat);
            if (k != null) ids.Add(k.Id);
            Console.WriteLine($"  cevap: {a.Text.Trim().Replace("\n", " / ")}");
            Console.WriteLine($"  oturum {k?.Id} · {k?.Turns}. soru · {a.Seconds:0.0} sn · {a.Model}");
            return a;
        }
        try
        {
            Console.WriteLine("1) Yeni sohbet, ilk soru");
            Ask("Sınama: gizli kelime MAVİ-KAPLAN-42. Bunu aklında tut, şimdilik yalnız 'tamam' yaz.");
            string first = Oturumlar.Get(chat)?.Id;
            Console.WriteLine("2) Aynı sohbet, geçmiş gönderilmeden");
            var r2 = Ask("Sınama: az önce söylediğim gizli kelime neydi? Yalnız kelimeyi yaz.");
            var k2 = Oturumlar.Get(chat);
            bool remembered = r2.Text.Contains("KAPLAN", StringComparison.OrdinalIgnoreCase) && k2?.Id == first && k2?.Turns == 2;

            Console.WriteLine("3) Oturum kaybolmuş (eşleşme var, Claude'da yok), addon geçmişi var");
            Oturumlar.Set(chat, Guid.NewGuid().ToString(), 5);
            var r3 = Ask("Sınama: gizli kelime neydi? Yalnız kelimeyi yaz, bilmiyorsan 'bilmiyorum' yaz.", new List<Kopru.Turn>
            {
                new() { Role = "oyuncu", Text = "Sınama: gizli kelime SARI-KARTAL-7. Bunu aklında tut." },
                new() { Role = "claude", Text = "tamam" },
            });
            var k3 = Oturumlar.Get(chat);
            bool recovered = r3.Text.Contains("KARTAL", StringComparison.OrdinalIgnoreCase) && k3?.Turns == 1 && k3?.Id != first;

            Console.WriteLine(remembered ? "HAFIZA: tamam" : "HAFIZA: SORUN");
            Console.WriteLine(recovered ? "KAYIP OTURUM: tamam" : "KAYIP OTURUM: SORUN");
            return remembered && recovered ? 0 : 1;
        }
        catch (Exception e)
        {
            Console.WriteLine("HATA: " + e.Message);
            return 1;
        }
        finally
        {
            Oturumlar.Remove(chat);
            int removed = 0;
            string projects = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude", "projects");
            foreach (var dir in Directory.Exists(projects) ? Directory.GetDirectories(projects, "*claude-wow-koprusu*") : Array.Empty<string>())
                foreach (var id in ids)
                {
                    string file = Path.Combine(dir, id + ".jsonl");
                    if (File.Exists(file)) { File.Delete(file); removed++; }
                }
            Console.WriteLine($"Temizlik: sınama eşleşmesi ve {removed} oturum dosyası silindi.");
        }
    }

    // --ekran-sinama: geçici bir "oyun klasörüne" büyük bir sınama resmi koyar (üstünde bir
    // kelime yazar), köprünün yoluyla bulup küçültür ve Claude'a sorar. Gerçek oyuna dokunmaz.
    static int ScreenshotTest()
    {
        UseUtf8Console();
        var cfg = Ayarlar.Load();
        cfg.Web = false;
        cfg.Length = "kisa";
        string wow = Path.Combine(Path.GetTempPath(), "claude-wow-ekran-sinama");
        cfg.WowDir = wow; // yalnız bu sınamada; ayar dosyası değişmez
        void Log(string s) => Console.WriteLine("  kayıt: " + s);
        try
        {
            Directory.CreateDirectory(Ekran.Dir(wow));
            long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            string shot = Path.Combine(Ekran.Dir(wow), "WoWScrnShot_sinama.jpg");
            using (var bmp = new Bitmap(3200, 1800))
            using (var g = Graphics.FromImage(bmp))
            using (var font = new Font("Arial", 120, FontStyle.Bold))
            {
                g.Clear(Color.FromArgb(25, 35, 55));
                g.DrawString("Görev: KIRMIZI-AYI-9", font, Brushes.Gold, 200, 750);
                bmp.Save(shot, System.Drawing.Imaging.ImageFormat.Jpeg);
            }
            var req = new Kopru.Request { Id = "e1", Question = "Ekranda hangi görev adı yazıyor? Yalnız adı yaz.", Shot = now, Context = "Sınama: oyun açık değil." };
            string image = Kopru.PrepareShot(cfg, req, Log).GetAwaiter().GetResult();
            using (var prepared = Image.FromFile(image))
                Console.WriteLine($"1) Hazırlanan resim: {prepared.Width}x{prepared.Height}, {new FileInfo(image).Length / 1024} KB (durum {req.ShotState})");
            var a = Kopru.AskClaude(cfg, req, Log, image).GetAwaiter().GetResult();
            File.Delete(image);
            Console.WriteLine($"   cevap: {a.Text.Trim().Replace("\n", " / ")} · {a.Seconds:0.0} sn · {a.Model}");
            bool seen = a.Text.Contains("KIRMIZI", StringComparison.OrdinalIgnoreCase);

            Console.WriteLine("2) Görüntü yok (o ana ait resim yok)");
            var missing = new Kopru.Request { Id = "e2", Question = "x", Shot = now - 3600 };
            string none = Kopru.PrepareShot(cfg, missing, Log).GetAwaiter().GetResult();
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

    // --yeni-sinama: 0.5 özellikleri. Önce ayıklayıcılar (Claude'suz), sonra gerçek çağrılar:
    // iki yönlü çeviri, rehber adımları, hatırlatma, web araması sırasında ilerleme ve iptal.
    static int FeaturesTest()
    {
        UseUtf8Console();
        var cfg = Ayarlar.Load();
        cfg.Length = "kisa";
        void Log(string s) => Console.WriteLine("  kayıt: " + s);
        var results = new List<(string Name, bool Ok)>();
        void Check(string name, bool ok) { results.Add((name, ok)); Console.WriteLine((ok ? "  tamam: " : "  SORUN: ") + name); }
        const string context = "Bölge: Elwynn Forest (Northshire Valley), koordinat 48.2, 42.1. Karakter: seviye 3 İnsan Savaşçı, Alliance. Görev defteri: A Threat Within; Kobold Camp Cleanup.";
        try
        {
            Console.WriteLine("1) Ayıklayıcılar");
            const string sample = "Plan şu.\n@adim Marshal McBride'a git | Elwynn Forest | 48.9 | 41.6 | A Threat Within\n@adım Hearthstone'u bağla | | | |\n@hatirlat seviye 10 | Sınıf eğitmenine git\n@hatirlat bolge Stormwind City | Bankaya uğra\n@hatirlat dakika 30 | Mola ver\n@hatirlat ay 3 | geçersiz";
            var steps = Kopru.ExtractSteps(sample, out string rest);
            var rems = Kopru.ExtractReminders(rest, out rest);
            Check("2 adım, ilki yerli ve görevli", steps.Count == 2 && steps[0].Map == "Elwynn Forest" && steps[0].Quest == "A Threat Within" && steps[1].Map == null);
            Check("3 hatırlatma (geçersiz atlandı)", rems.Count == 3 && rems[0].When == "level" && rems[1].When == "zone" && rems[2].When == "time");
            Check("satırlar metinden silindi", rest.Trim() == "Plan şu.");
            var deathReq = new Kopru.Request { Question = "neden öldüm", Death = "Son darbe: Fireball (Kobold Geomancer)" };
            Check("ölüm kaydı isteme giriyor", Istem.Prompt(deathReq, cfg).Contains("ÖLÜM KAYDI") && Istem.Prompt(deathReq, cfg).Contains("Fireball"));

            Console.WriteLine("2) Çeviri: İngilizceden Türkçeye");
            var tr = Kopru.AskClaude(cfg, new Kopru.Request { Kind = "tr", Question = "LF1M tank for DM, need heals too, pst", From = "Arthas-Realm" }, Log).GetAwaiter().GetResult();
            Console.WriteLine("  cevap: " + tr.Text.Trim());
            Check("tek satır Türkçe çeviri", !tr.Text.Trim().Contains('\n') && tr.Text.Length > 5);

            Console.WriteLine("3) Çeviri: Türkçeden İngilizceye");
            var en = Kopru.AskClaude(cfg, new Kopru.Request { Kind = "tren", Question = "grup arıyorum, tankım, Deadmines için" }, Log).GetAwaiter().GetResult();
            Console.WriteLine("  cevap: " + en.Text.Trim());
            Check("İngilizce çeviri", System.Text.RegularExpressions.Regex.IsMatch(en.Text, @"\b(LFG|tank|group|Deadmines|DM)\b", System.Text.RegularExpressions.RegexOptions.IgnoreCase));

            var offline = cfg.Copy();
            offline.Web = false;
            Console.WriteLine("4) Rehber modu");
            var g = Kopru.AskClaude(offline, new Kopru.Request { Question = "Rehber: 5. seviyeye kadar plan", Guide = true, Context = context }, Log).GetAwaiter().GetResult();
            var gSteps = Kopru.ExtractSteps(Kopru.ExtractPoints(g.Text, out string gClean).Count >= 0 ? gClean : g.Text, out _);
            foreach (var s in gSteps) Console.WriteLine($"  adım: {s.Text} | {s.Map} {s.X} {s.Y} | {s.Quest}");
            Check("en az 3 adım", gSteps.Count >= 3);

            Console.WriteLine("5) Hatırlatma");
            var r = Kopru.AskClaude(offline, new Kopru.Request { Question = "10. seviye olunca bana sınıf eğitmenine gitmeyi hatırlat", Context = context }, Log).GetAwaiter().GetResult();
            var rList = Kopru.ExtractReminders(r.Text, out string rClean);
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
                Kopru.AskClaude(webCfg, new Kopru.Request { Question = "Web'de ara: WoW Classic Hogger hangi seviye ve nerede dolaşıyor? Wowhead'e bak.", Context = context },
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

    // --alti-sinama [--cevrimdisi]: 0.6 özellikleri. Makro ayıklayıcı, posta kutusu ve istem dili
    // (Claude'suz), sonra gerçek çağrılar: makro isteyen soru ve zindan kartı.
    static int Features06Test(bool offlineOnly)
    {
        UseUtf8Console();
        var cfg = Ayarlar.Load();
        cfg.Length = "kisa";
        void Log(string s) => Console.WriteLine("  kayıt: " + s);
        var results = new List<(string Name, bool Ok)>();
        void Check(string name, bool ok) { results.Add((name, ok)); Console.WriteLine((ok ? "  tamam: " : "  SORUN: ") + name); }
        const string context = "Bölge: Westfall, koordinat 56.3, 47.5. Karakter: seviye 18 İnsan Savaşçı, Alliance. Grupta (5 kişi). Görev defteri: The Defias Brotherhood; Red Silk Bandanas.\nOyun istemcisinin dili: enUS";
        try
        {
            Console.WriteLine("1) Makro ayıklayıcı");
            const string sample = "Şu makroyu kullan.\n@makro Charge Hamstring\n```\n#showtooltip Charge\n- /cast Charge\n/cast Hamstring\n```\n@makro-son\nSonra şunu da dene:\n@makro Çok uzun bir makro adı burada\n/startattack\n/cast Heroic Strike\nBu satır cevapta kalmalı.\n@makro-son";
            var macros = Kopru.ExtractMacros(sample, out string rest);
            foreach (var m in macros) Console.WriteLine($"  makro: [{m.Name}] {m.Body.Replace("\n", " / ")}");
            Console.WriteLine("  kalan: " + rest.Replace("\n", " / "));
            Check("2 makro", macros.Count == 2);
            Check("çit ve madde işareti atıldı", macros.Count > 0 && macros[0].Body == "#showtooltip Charge\n/cast Charge\n/cast Hamstring");
            Check("ad 16 harfe kısaldı", macros.Count > 1 && macros[1].Name.Length <= 16 && macros[1].Body == "/startattack\n/cast Heroic Strike");
            Check("makro satırları metinden silindi, düz metin kaldı",
                rest.Contains("Şu makroyu kullan.") && rest.Contains("Bu satır cevapta kalmalı.") && !rest.Contains("/cast") && !rest.Contains("@makro"));
            var inbox = Kopru.InboxSource(new[] { new Kopru.StoredAnswer { Id = "1", Ok = true, Text = "x", Macros = macros } }, cfg);
            Check("posta kutusunda makrolar", inbox.Contains("macros = { { name = \"Charge Hamstring\", body = \"#showtooltip Charge\\n/cast Charge\\n/cast Hamstring\" }"));
            var none = Kopru.ExtractMacros("Makro yok burada.\n/cast tek başına satır", out string same);
            Check("@makro yoksa dokunulmaz", none.Count == 0 && same == "Makro yok burada.\n/cast tek başına satır");
            Console.WriteLine("   Eylem çubuğu ayıklayıcı");
            const string barSample = "Farm için şu düzen:\n1: Charge ile gir.\n@cubuk 1 Charge\n- @çubuk 2: `Heroic Strike`\n@cubuk 3 - Rend.\n@cubuk 0 Hearthstone\n@cubuk 2 Cleave\n@cubuk 13 Yanlış\n@cubuk 4\nBitti.";
            var bar = Kopru.ExtractBar(barSample, out string barRest);
            foreach (var b in bar) Console.WriteLine($"  çubuk: {b.Slot} [{b.Name}]");
            Console.WriteLine("  kalan: " + barRest.Replace("\n", " / "));
            Check("4 yuva: 1 Charge, 2 Heroic Strike, 3 Rend, 10 Hearthstone",
                bar.Count == 4 && bar[0].Slot == 1 && bar[0].Name == "Charge" && bar[1].Name == "Heroic Strike" && bar[2].Name == "Rend" && bar[3].Slot == 10 && bar[3].Name == "Hearthstone");
            Check("@cubuk satırları metinden silindi, düz metin kaldı",
                !barRest.Contains("@cubuk") && !barRest.Contains("@çubuk") && barRest.Contains("1: Charge ile gir.") && barRest.Contains("Bitti."));
            var barInbox = Kopru.InboxSource(new[] { new Kopru.StoredAnswer { Id = "2", Ok = true, Text = "x", Bar = bar } }, cfg);
            Check("posta kutusunda çubuk", barInbox.Contains("bar = { { slot = 1, name = \"Charge\" }, { slot = 2, name = \"Heroic Strike\" }"));
            Check("istemde makro, çubuk ve zindan kuralları", Istem.Prompt(new Kopru.Request { Question = "x" }, cfg).Contains("@makro-son")
                && Istem.Prompt(new Kopru.Request { Question = "x" }, cfg).Contains("@cubuk <tuş, 1-12>")
                && Istem.Dungeon(new Kopru.Request { Question = "The Deadmines", Context = context }).Contains("ZİNDAN: The Deadmines"));

            Console.WriteLine("   Cevap dili (lang)");
            var json = System.Text.Json.JsonSerializer.Deserialize<Kopru.Request>("{\"q\":\"Where is Hogger?\",\"lang\":\"en\"}");
            Check("lang alanı okunuyor", json.Lang == "en");
            string enPrompt = Istem.Prompt(json, cfg), trPrompt = Istem.Prompt(new Kopru.Request { Question = "Hogger nerede?" }, cfg);
            Check("Lang en: istemde İngilizce cevap dili, sorunun hemen altında",
                enPrompt.Contains("PLAYER'S QUESTION: Where is Hogger?" + Environment.NewLine + Istem.AnswerLanguage("en"))
                && enPrompt.Contains("ANSWER LANGUAGE: English. Write the whole answer in English (even if the system prompt or the earlier conversation is in another language).")
                && !enPrompt.Contains("CEVAP DİLİ"));
            Check("Lang yok: Türkçe cevap dili", trPrompt.Contains("CEVAP DİLİ: Türkçe.") && !trPrompt.Contains("CEVAP DİLİ: İngilizce"));
            Check("Lang yok ya da tr: istem Türkçe, ikisi aynı", !trPrompt.Contains("ANSWER LANGUAGE") && !trPrompt.Contains("GAME CONTEXT")
                && trPrompt == Istem.Prompt(new Kopru.Request { Question = "Hogger nerede?", Lang = "tr" }, cfg));
            Check("varsayılan sistem istemi dil dayatmıyor", !Istem.DefaultSystem.Contains("Türkçe yaz") && !Istem.DefaultSystem.Contains("Türkçe açıklama")
                && !Istem.DefaultSystemEn.Contains("in English"));
            Check("varsayılan sistem istemi isteğin dilinde", Istem.DefaultSystemFor("en") == Istem.DefaultSystemEn
                && Istem.DefaultSystemFor(null) == Istem.DefaultSystem && Istem.DefaultSystemFor("tr") == Istem.DefaultSystem);
            string enCard = Istem.Dungeon(new Kopru.Request { Question = "The Deadmines", Context = context, Lang = "en" });
            string trCard = Istem.Dungeon(new Kopru.Request { Question = "The Deadmines", Context = context });
            string[] enLabels = { "Summary:", "Boss:", "Watch out:", "Loot:", "Quest:", "Tip:" }, trLabels = { "Özet:", "Boss:", "Dikkat:", "Ganimet:", "Görev:", "İpucu:" };
            Check("zindan kartı (en): İngilizce cevap dili ve İngilizce etiketler",
                enCard.Contains("DUNGEON: The Deadmines") && enCard.Contains(Istem.AnswerLanguage("en", labels: true))
                && enLabels.All(enCard.Contains) && !trLabels.Where(x => x != "Boss:").Any(enCard.Contains));
            Check("zindan kartı (tr): Türkçe cevap dili ve Türkçe etiketler",
                trCard.Contains("CEVAP DİLİ: Türkçe.") && trLabels.All(trCard.Contains) && !enLabels.Where(x => x != "Boss:").Any(trCard.Contains));
            string trEn = Istem.Translate(new Kopru.Request { Kind = "tr", Question = "LF1M tank", Lang = "en" });
            Check("çeviri tr türü, Lang en: İngilizceye", trEn.Contains("into English") && !trEn.Contains("Türkçe") && !trEn.Contains("İngilizce"));
            Check("çeviri tr türü, Lang yok: Türkçeye", Istem.Translate(new Kopru.Request { Kind = "tr", Question = "LF1M tank" }).Contains("Türkçeye çevir"));
            Check("çeviri tren türü: kaynak Türkçe sayılmıyor", !Istem.Translate(new Kopru.Request { Kind = "tren", Question = "x" }).Contains("Türkçe metni"));
            Check("oyuna giden metin isteğin dilinde", Dil.T("en", "a", "b") == "b" && Dil.T(null, "a", "b") == "a" && Dil.T("", "a", "b") == "a" && Dil.T("EN", "a", "b") == "b");

            // Lang en: istemin tamamı İngilizce. Türkçe harf yalnız isteğin kendi alanlarından gelebilir
            // (oyuncunun sorusu, bağlam, geçmiş, mesajı yazanın adı): onlar çıkarılınca hiç kalmamalı.
            var history = new List<Kopru.Turn> { new() { Role = "oyuncu", Text = "selam, nasılsın" }, new() { Role = "claude", Text = "iyiyim" } };
            var enFull = new Kopru.Request { Question = "Where is Hogger?", Context = "Zone: Westfall, 56.3, 47.5.", Death = "Killing blow: Fireball", History = history, ShotState = "var", Lang = "en" };
            var enGuideReq = new Kopru.Request { Question = "Plan to level 20", Context = "Zone: Westfall", Guide = true, ShotState = "yok", History = history, Lang = "en" };
            var trGuideReq = new Kopru.Request { Question = "20'ye kadar plan", Context = context, Guide = true };
            var shortOff = cfg.Copy(); shortOff.Length = "kisa"; shortOff.Web = false;
            var longOn = cfg.Copy(); longOn.Length = "detayli"; longOn.Web = true;
            var normal = cfg.Copy(); normal.Length = "normal";
            var enTranslate = new Kopru.Request { Kind = "tr", Question = "selam millet", From = "Çağrı-Realm", Lang = "en" };
            var enTren = new Kopru.Request { Kind = "tren", Question = "grup arıyorum, tankım", Lang = "en" };
            string enAll = string.Join("\n", Istem.DefaultSystemFor("en"),
                Istem.Prompt(enFull, shortOff), Istem.Prompt(enFull, normal, withHistory: false), Istem.Prompt(enGuideReq, longOn),
                Istem.Dungeon(new Kopru.Request { Question = "The Deadmines", Context = "Zone: Westfall", Lang = "en" }),
                Istem.Dungeon(new Kopru.Request { Question = "The Deadmines", Lang = "en" }),
                Istem.TranslateSystemFor("en"), Istem.Translate(enTranslate), Istem.Translate(enTren));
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
            string[] tokens = { "@nokta <", "@adim <", "@hatirlat seviye <N> | ", "@hatirlat bolge <", "@hatirlat dakika <N> | ", "@makro <", "\n@makro-son", "@cubuk <", "@cubuk 1 Charge" };
            string trAll = Istem.Prompt(new Kopru.Request { Question = "x", Context = context }, cfg) + Istem.Prompt(trGuideReq, cfg);
            Check("işaretler ve anahtar kelimeler iki dilde aynen", tokens.All(enAll.Contains) && tokens.All(trAll.Contains)
                && new[] { "seviye, bolge and dakika exactly", "@makro and @makro-son exactly", "@cubuk exactly", "@nokta exactly", "@adim exactly" }.All(enAll.Contains));
            int[] Marks(string p) => new[] { Kopru.ExtractPoints(p, out _).Count, Kopru.ExtractSteps(p, out _).Count, Kopru.ExtractReminders(p, out _).Count,
                Kopru.ExtractMacros(p, out _).Count, Kopru.ExtractBar(p, out _).Count };
            var enPlainMarks = Marks(Istem.Prompt(enFull, cfg)); var trPlainMarks = Marks(Istem.Prompt(new Kopru.Request { Question = "x", Context = context }, cfg));
            var enGuideMarks = Marks(Istem.Prompt(enGuideReq, cfg)); var trGuideMarks = Marks(Istem.Prompt(trGuideReq, cfg));
            Console.WriteLine($"  istemdeki örnek satırlar (nokta, adım, hatırlatma, makro, çubuk): tr {string.Join(",", trPlainMarks)} / {string.Join(",", trGuideMarks)}, en {string.Join(",", enPlainMarks)} / {string.Join(",", enGuideMarks)}");
            Check("örnek satırlar iki dilde ayrıştırıcıda aynı sonucu veriyor", enPlainMarks.SequenceEqual(trPlainMarks) && enGuideMarks.SequenceEqual(trGuideMarks)
                && enPlainMarks[2] == 1 && enPlainMarks[3] == 1 && enPlainMarks[4] == 2 && enGuideMarks[1] == 1);

            if (!offlineOnly)
            {
                var offline = cfg.Copy();
                offline.Web = false;
                Console.WriteLine("2) Makro isteyen soru");
                var a = Kopru.AskClaude(offline, new Kopru.Request { Question = "Bana tek tuşla önce Charge sonra Hamstring yapan bir makro yaz.", Context = context }, Log).GetAwaiter().GetResult();
                var got = Kopru.ExtractMacros(a.Text, out string aClean);
                Console.WriteLine("  cevap: " + aClean.Trim().Replace("\n", " / "));
                foreach (var m in got) Console.WriteLine($"  makro: [{m.Name}] {m.Body.Replace("\n", " / ")}");
                Check("en az 1 makro, /cast satırlı, 255 karakterden kısa", got.Count >= 1 && got[0].Body.Contains("/cast") && System.Text.Encoding.UTF8.GetByteCount(got[0].Body) <= 255);

                Console.WriteLine("2b) Yetenek dizilimi isteyen soru");
                var r = Kopru.AskClaude(offline, new Kopru.Request { Question = "Farm yaparken hangi yeteneği hangi tuşa koyayım? 1-2-3-4 diye diz.", Context = context }, Log).GetAwaiter().GetResult();
                var rm = Kopru.ExtractMacros(r.Text, out string rClean);
                var rb = Kopru.ExtractBar(rClean, out rClean);
                Console.WriteLine("  cevap: " + rClean.Trim().Replace("\n", " / "));
                foreach (var b in rb) Console.WriteLine($"  çubuk: {b.Slot} [{b.Name}]");
                Check("en az 3 yuva, 1-4 arasında, İngilizce adlar", rb.Count >= 3 && rb.All(b => b.Slot >= 1 && b.Slot <= 12)
                    && rb.All(b => b.Name.All(c => c < 128)));
                var plain = Kopru.AskClaude(offline, new Kopru.Request { Question = "Westfall'da en yakın uçuş noktası nerede?", Context = context }, Log).GetAwaiter().GetResult();
                Check("dizilim sorulmayınca @cubuk yok", !plain.Text.Contains("@cubuk") && !plain.Text.Contains("@çubuk"));

                Console.WriteLine("3) Zindan kartı");
                var card = Kopru.AskClaude(cfg, new Kopru.Request { Kind = "zindan", Question = "The Deadmines", Context = context }, Log).GetAwaiter().GetResult();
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

    // --oku-sinama <wav>: sesi uygulamayla aynı yolla seçer, örnek cümleyi hoparlöre
    // değil WAV dosyasına okur, seçilen sesi ve bütün sesleri yazar.
    static int SpeechTest(string wav)
    {
        UseUtf8Console();
        try
        {
            var cfg = Ayarlar.Load();
            var voices = Okuyucu.Voices();
            Console.WriteLine($"Kullanılabilir sesler ({voices.Count}):");
            foreach (var v in voices)
                Console.WriteLine($"  [{(v.OneCore ? "OneCore" : "SAPI5")}] {v.Description} · {v.Language}{(v.Turkish ? " · Türkçe" : "")} · {v.Id}");
            Console.WriteLine("Ayarlı ses: " + (string.IsNullOrEmpty(cfg.SpeechVoice) ? "otomatik" : cfg.SpeechVoice) + $", hız {cfg.SpeechRate}");
            var chosen = Okuyucu.RenderToWav(Okuyucu.Sample, cfg, wav, Dil.Code);
            Console.WriteLine("Seçilen ses: " + chosen.Description);
            Console.WriteLine("Okunan cümle: " + Okuyucu.Sample);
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
