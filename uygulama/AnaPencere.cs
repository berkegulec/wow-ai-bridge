using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace ClaudeWowKoprusu;

// Uygulamanın penceresi: durum, Claude ayarları, etkinlik kaydı ve tepsi simgesi.
class AnaPencere : Form
{
    static readonly Color Accent = Color.FromArgb(217, 119, 87);
    static readonly Color Good = Color.FromArgb(46, 160, 67);
    static readonly Color Warn = Color.FromArgb(214, 140, 30);
    static readonly Color Bad = Color.FromArgb(205, 60, 60);
    static readonly Color Muted = Color.FromArgb(120, 120, 120);

    class Row
    {
        public Label Dot, Text;
        public Button Action;
    }

    readonly Ayarlar cfg;
    readonly Kopru kopru;
    readonly NotifyIcon tray;
    readonly Icon appIcon;
    readonly System.Windows.Forms.Timer refreshTimer;
    bool allowShow, exiting, trayTipShown, busyAction;
    ClaudeIstemci.Status claude;
    DateTime claudeCheckedAt = DateTime.MinValue;
    string lastAnswerInfo;

    Row rowWow, rowAddon, rowVoice, rowClaude, rowGame;
    ComboBox modelBox, lengthBox, speechVoiceBox;
    CheckBox webBox, asciiBox, autoStartBox, trayBox, readAloudBox;
    RichTextBox logBox;
    TextBox testBox;
    Button testButton;
    GecmisPenceresi historyWindow;
    IReadOnlyList<Okuyucu.Ses> speechVoices = Array.Empty<Okuyucu.Ses>();
    bool fillingVoices;
    const string AutoVoice = "Otomatik (Türkçe varsa)";

    public AnaPencere(bool startHidden)
    {
        allowShow = !startHidden;
        Directory.CreateDirectory(Yollar.DataDir);
        cfg = Ayarlar.Load();
        if (!Yollar.IsWowDir(cfg.WowDir))
        {
            cfg.WowDir = Yollar.DetectWow();
            cfg.Save();
        }

        appIcon = MakeIcon();
        Text = "Claude WoW Köprüsü";
        Icon = appIcon;
        Font = new Font("Segoe UI", 9.5f);
        AutoScaleMode = AutoScaleMode.Dpi;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(820, 790);
        MinimumSize = new Size(700, 650);

        BuildUi();

        tray = new NotifyIcon { Icon = appIcon, Text = "Claude WoW Köprüsü", Visible = true };
        var menu = new ContextMenuStrip();
        menu.Items.Add("Pencereyi aç", null, (_, _) => ShowFromTray());
        menu.Items.Add("Sesli okumayı durdur", null, (_, _) => Okuyucu.Stop());
        menu.Items.Add("Çıkış", null, (_, _) => ExitApp());
        tray.ContextMenuStrip = menu;
        tray.DoubleClick += (_, _) => ShowFromTray();

        kopru = new Kopru(() => cfg, s => RunOnUi(() => AppendLog(s, Muted)));
        kopru.Received += r => RunOnUi(() =>
        {
            AppendLog($"Soru geldi ({(r.Source == "pano" ? "pano" : "görünmez ses")}): {r.Question}", Color.FromArgb(40, 110, 200));
            RefreshStatus();
        });
        kopru.Answered += a => RunOnUi(() =>
        {
            lastAnswerInfo = a.Ok ? $"son cevap {a.At:HH:mm} · {a.Seconds:0} sn" : $"son soru {a.At:HH:mm} · hata";
            if (a.Ok) AppendLog($"Cevap ({a.Seconds:0} sn, {a.Model}): {a.Answer.Replace("||", "|")}", Color.FromArgb(150, 80, 40));
            else AppendLog("Hata: " + a.Answer, Bad);
            RefreshStatus();
        });
        kopru.Start();
        LoadSpeechVoices();

        refreshTimer = new System.Windows.Forms.Timer { Interval = 4000 };
        refreshTimer.Tick += (_, _) => RefreshStatus();
        refreshTimer.Start();

        if (!IsHandleCreated) CreateHandle(); // tepside başlasa da pano dinlensin
        AppendLog("Uygulama başladı. Oyundaki sorular buraya düşer.", Muted);
        RefreshStatus();
        _ = CheckClaude();
    }

    // ---- Arayüz -------------------------------------------------------------

    void BuildUi()
    {
        var root = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, Padding = new Padding(14, 10, 14, 12) };
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        Controls.Add(root);

        // Başlık
        var header = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, Dock = DockStyle.Fill, WrapContents = false, Margin = new Padding(0, 0, 0, 6) };
        header.Controls.Add(new Label { Text = "Claude WoW Köprüsü", Font = new Font("Segoe UI Semibold", 16f), ForeColor = Accent, AutoSize = true, Margin = new Padding(0) });
        header.Controls.Add(new Label
        {
            Text = "WoW Forever'daki Claude Sohbet addon'unun bilgisayar tarafı. Açık kaldıkça oyundaki soruları Claude'a iletir ve cevabı oyuna geri koyar.",
            ForeColor = Muted, AutoSize = true, MaximumSize = new Size(760, 0), Margin = new Padding(2, 2, 0, 0),
        });
        root.Controls.Add(header);

        // Durum
        var statusGrid = Grid(4);
        statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 22));
        statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 150));
        statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        rowWow = AddRow(statusGrid, "Oyun klasörü", "Değiştir…", OnWowFolder);
        rowAddon = AddRow(statusGrid, "Addon", "Kur", OnAddon);
        rowVoice = AddRow(statusGrid, "Görünmez gönderim", "Kur", OnVoice);
        rowClaude = AddRow(statusGrid, "Claude Code", "Yenile", OnClaude);
        rowGame = AddRow(statusGrid, "Oyun bağlantısı", "Kayıtlar", (_, _) => OpenFolder(Yollar.DataDir));
        root.Controls.Add(Group("Durum", statusGrid));

        // Claude ayarları
        var settings = Grid(3);
        settings.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 150));
        settings.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        settings.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

        modelBox = Combo(Ayarlar.Models.Select(m => m.Label), Array.FindIndex(Ayarlar.Models, m => m.Key == (cfg.Model ?? "")));
        modelBox.SelectedIndexChanged += (_, _) => { cfg.Model = Ayarlar.Models[modelBox.SelectedIndex].Key; SettingsChanged(); };
        AddSetting(settings, "Model", modelBox);

        lengthBox = Combo(Ayarlar.Lengths.Select(m => m.Label), Array.FindIndex(Ayarlar.Lengths, m => m.Key == cfg.Length));
        lengthBox.SelectedIndexChanged += (_, _) => { cfg.Length = Ayarlar.Lengths[lengthBox.SelectedIndex].Key; SettingsChanged(); };
        AddSetting(settings, "Cevap uzunluğu", lengthBox);

        webBox = Check("Forever'a özgü yeni içerik için web'de ara (Wowhead, wiki). Cevaplar biraz daha geç gelir.", cfg.Web);
        webBox.CheckedChanged += (_, _) => { cfg.Web = webBox.Checked; SettingsChanged(); };
        AddSetting(settings, "Web araması", webBox);

        asciiBox = Check("Türkçe harfleri sadeleştir (ğ → g, ş → s, ı → i). Oyunda harfler kutu gibi görünürse aç.", cfg.Ascii);
        asciiBox.CheckedChanged += (_, _) => { cfg.Ascii = asciiBox.Checked; SettingsChanged(); };
        AddSetting(settings, "Harfler", asciiBox);

        var speech = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0) };
        readAloudBox = Check("Cevapları sesli oku", cfg.ReadAloud);
        readAloudBox.Margin = new Padding(0, 6, 14, 2);
        readAloudBox.CheckedChanged += (_, _) => { cfg.ReadAloud = readAloudBox.Checked; cfg.Save(); };
        speechVoiceBox = Combo(new[] { AutoVoice }, 0);
        speechVoiceBox.Width = 280;
        speechVoiceBox.DropDownWidth = 420;
        speechVoiceBox.SelectedIndexChanged += (_, _) =>
        {
            if (fillingVoices) return;
            int i = speechVoiceBox.SelectedIndex - 1;
            cfg.SpeechVoice = i >= 0 && i < speechVoices.Count ? speechVoices[i].Id : "";
            cfg.Save();
        };
        var tryVoice = new Button { Text = "Dene", AutoSize = true, Margin = new Padding(6, 2, 0, 2) };
        tryVoice.Click += (_, _) => Okuyucu.Speak(Okuyucu.Sample, cfg, e => RunOnUi(() => AppendLog("Sesli okunamadı: " + e, Bad)));
        var stopVoice = new Button { Text = "Durdur", AutoSize = true, Margin = new Padding(6, 2, 0, 2) };
        stopVoice.Click += (_, _) => Okuyucu.Stop();
        speech.Controls.AddRange(new Control[] { readAloudBox, speechVoiceBox, tryVoice, stopVoice });
        AddSetting(settings, "Sesli okuma", speech);

        var promptButton = new Button { Text = "Sistem istemini düzenle…", AutoSize = true };
        promptButton.Click += (_, _) => EditSystemPrompt();
        AddSetting(settings, "Claude'un talimatı", promptButton);
        root.Controls.Add(Group("Claude ayarları", settings));

        // Uygulama
        var appFlow = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, Dock = DockStyle.Fill, WrapContents = false };
        autoStartBox = Check("Windows açılınca başlat (sistem tepsisinde, pencere açılmadan)", Kurulum.AutoStart);
        autoStartBox.CheckedChanged += (_, _) =>
        {
            try { Kurulum.AutoStart = autoStartBox.Checked; }
            catch (Exception e) { AppendLog("Windows açılışı ayarlanamadı: " + e.Message, Bad); }
        };
        trayBox = Check("Pencereyi kapatınca sistem tepsisinde çalışmaya devam et", cfg.KeepInTray);
        trayBox.CheckedChanged += (_, _) => { cfg.KeepInTray = trayBox.Checked; cfg.Save(); };
        appFlow.Controls.Add(autoStartBox);
        appFlow.Controls.Add(trayBox);
        root.Controls.Add(Group("Uygulama", appFlow));

        // Etkinlik
        var activity = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 3, RowCount = 2 };
        activity.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        activity.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        activity.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        activity.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        activity.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        logBox = new RichTextBox
        {
            Dock = DockStyle.Fill, ReadOnly = true, BorderStyle = BorderStyle.None, BackColor = Color.FromArgb(250, 248, 246),
            Font = new Font("Segoe UI", 9.5f), DetectUrls = false, ScrollBars = RichTextBoxScrollBars.Vertical,
        };
        activity.Controls.Add(logBox, 0, 0);
        activity.SetColumnSpan(logBox, 3);
        testBox = new TextBox { Dock = DockStyle.Fill, PlaceholderText = "Oyunu açmadan dene: bir soru yaz (ör. Hogger nerede?)", Margin = new Padding(0, 6, 6, 0) };
        testBox.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; _ = RunTest(); } };
        testButton = new Button { Text = "Claude'a sor", AutoSize = true, Margin = new Padding(0, 5, 0, 0) };
        testButton.Click += (_, _) => _ = RunTest();
        var historyButton = new Button { Text = "Geçmiş", AutoSize = true, Margin = new Padding(6, 5, 0, 0) };
        historyButton.Click += (_, _) => OpenHistory();
        var sessionsButton = new Button { Text = "Oturumlar", AutoSize = true, Margin = new Padding(6, 5, 0, 0) };
        sessionsButton.Click += (_, _) => OpenSessions();
        var historyButtons = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = Padding.Empty };
        historyButtons.Controls.AddRange(new Control[] { historyButton, sessionsButton });
        activity.Controls.Add(testBox, 0, 1);
        activity.Controls.Add(testButton, 1, 1);
        activity.Controls.Add(historyButtons, 2, 1);
        var activityGroup = Group("Etkinlik", activity);
        activityGroup.Dock = DockStyle.Fill;
        activityGroup.AutoSize = false;
        root.Controls.Add(activityGroup);
    }

    static TableLayoutPanel Grid(int columns) =>
        new() { ColumnCount = columns, AutoSize = true, Dock = DockStyle.Fill, Margin = new Padding(0) };

    static GroupBox Group(string title, Control content)
    {
        var g = new GroupBox { Text = title, Dock = DockStyle.Fill, AutoSize = true, Padding = new Padding(10, 6, 10, 8), Margin = new Padding(0, 4, 0, 4) };
        content.Dock = DockStyle.Fill;
        g.Controls.Add(content);
        return g;
    }

    Row AddRow(TableLayoutPanel grid, string title, string action, EventHandler onClick)
    {
        int r = grid.RowCount++;
        grid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        var row = new Row
        {
            Dot = new Label { Text = "●", ForeColor = Muted, AutoSize = true, Anchor = AnchorStyles.Left, Margin = new Padding(0, 6, 0, 6) },
            Text = new Label { AutoSize = true, Anchor = AnchorStyles.Left, MaximumSize = new Size(470, 0), Margin = new Padding(0, 6, 6, 6) },
            Action = new Button { Text = action, AutoSize = true, Anchor = AnchorStyles.Right, Margin = new Padding(0, 2, 0, 2) },
        };
        row.Action.Click += onClick;
        grid.Controls.Add(row.Dot, 0, r);
        grid.Controls.Add(new Label { Text = title, AutoSize = true, Anchor = AnchorStyles.Left, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 6, 6, 6) }, 1, r);
        grid.Controls.Add(row.Text, 2, r);
        grid.Controls.Add(row.Action, 3, r);
        return row;
    }

    void AddSetting(TableLayoutPanel grid, string title, Control control)
    {
        int r = grid.RowCount++;
        grid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        grid.Controls.Add(new Label { Text = title, AutoSize = true, Anchor = AnchorStyles.Left, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 7, 6, 7) }, 0, r);
        control.Anchor = AnchorStyles.Left;
        grid.Controls.Add(control, 1, r);
        grid.SetColumnSpan(control, 2);
    }

    static ComboBox Combo(IEnumerable<string> items, int selected)
    {
        var c = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 320, Margin = new Padding(0, 3, 0, 3) };
        c.Items.AddRange(items.Cast<object>().ToArray());
        c.SelectedIndex = Math.Max(0, selected);
        return c;
    }

    static CheckBox Check(string text, bool value) =>
        new() { Text = text, Checked = value, AutoSize = true, MaximumSize = new Size(600, 0), Margin = new Padding(0, 4, 0, 4) };

    static void Set(Row row, Color color, string text, string action = null, bool enabled = true)
    {
        row.Dot.ForeColor = color;
        row.Text.Text = text;
        if (action == null)
        {
            row.Action.Visible = false;
        }
        else
        {
            row.Action.Visible = true;
            row.Action.Text = action;
            row.Action.Enabled = enabled;
        }
    }

    // ---- Durum --------------------------------------------------------------

    void RefreshStatus()
    {
        string wow = cfg.WowDir;
        bool hasWow = Yollar.IsWowDir(wow);
        Set(rowWow, hasWow ? Good : Bad, hasWow ? wow : "WoW Forever klasörü bulunamadı. Değiştir'e basıp _forever_ klasörünü seç.", "Değiştir…", !busyAction);

        if (!hasWow)
        {
            Set(rowAddon, Muted, "Önce oyun klasörünü seç.", "Kur", false);
        }
        else
        {
            string installed = Kurulum.InstalledAddonVersion(wow);
            string bundled = Kurulum.BundledAddonVersion;
            if (installed == null)
                Set(rowAddon, Bad, "Kurulu değil.", "Kur", !busyAction);
            else if (installed != bundled)
                Set(rowAddon, Warn, $"Eski sürüm ({installed}); yenisi {bundled}.", "Güncelle", !busyAction);
            else if (!Kurulum.IsAddonComplete(wow))
                Set(rowAddon, Warn, $"Sürüm {installed}, ama bazı dosyalar eksik.", "Onar", !busyAction);
            else
                Set(rowAddon, Good, $"Kurulu (sürüm {installed}). Kurduktan sonra oyunu bir kez tamamen kapatıp aç.", "Yeniden kur", !busyAction);
        }

        if (Kurulum.IsVoiceInstalled())
            Set(rowVoice, Good, "Kurulu: oyundaki sorular görünmez gönderilir.", "Kaldır", !busyAction);
        else
            Set(rowVoice, Warn, "Kurulu değil: oyunda her soruda Ctrl+C gerekir. Kur bir kez yönetici izni ister.", "Kur", !busyAction);

        if (claude == null)
            Set(rowClaude, Muted, "Kontrol ediliyor…", "Yenile", false);
        else if (claude.Path == null)
            Set(rowClaude, Bad, "Claude Code bulunamadı.", "Kur", !busyAction);
        else if (!claude.LoggedIn)
            Set(rowClaude, Warn, $"{claude.Version} · giriş yapılmamış{(claude.Error != null ? " (" + claude.Error + ")" : "")}", "Giriş yap", !busyAction);
        else
            Set(rowClaude, Good, $"{claude.Version} · giriş yapıldı ({MethodLabel(claude.Method)})", "Yenile", !busyAction);

        bool running = Yollar.IsWowRunning();
        string game = running ? "Oyun açık" : "Oyun kapalı";
        if (kopru != null && kopru.Busy) game += " · Claude düşünüyor…";
        else if (lastAnswerInfo != null) game += " · " + lastAnswerInfo;
        else game += " · henüz soru gelmedi";
        Set(rowGame, running ? Good : Muted, game, "Kayıtlar");

        if (kopru != null)
        {
            kopru.Reason = claude == null ? null : claude.Path == null ? "problem" : !claude.LoggedIn ? "need-login" : null;
        }
        if (DateTime.Now - claudeCheckedAt > TimeSpan.FromMinutes(10)) _ = CheckClaude();
    }

    static string MethodLabel(string method) => method switch
    {
        "claude.ai" => "Claude aboneliği",
        "oauth_token" => "Claude aboneliği",
        null => "Claude",
        _ => method,
    };

    async Task CheckClaude()
    {
        claudeCheckedAt = DateTime.Now;
        try
        {
            claude = await ClaudeIstemci.GetStatus(cfg.ClaudePath);
        }
        catch (Exception e)
        {
            claude = new ClaudeIstemci.Status(null, null, false, null, e.Message);
        }
        RunOnUi(RefreshStatus);
    }

    // ---- Düğmeler -----------------------------------------------------------

    void OnWowFolder(object sender, EventArgs e)
    {
        using var dlg = new FolderBrowserDialog { Description = "WoW Forever klasörünü seç (içinde Wow.exe olan _forever_ klasörü)", UseDescriptionForTitle = true };
        if (Yollar.IsWowDir(cfg.WowDir)) dlg.InitialDirectory = cfg.WowDir;
        if (dlg.ShowDialog(this) != DialogResult.OK) return;
        string dir = dlg.SelectedPath;
        if (!Yollar.IsWowDir(dir) && Yollar.IsWowDir(Path.Combine(dir, "_forever_"))) dir = Path.Combine(dir, "_forever_");
        if (!Yollar.IsWowDir(dir))
        {
            MessageBox.Show(this, "Bu klasörde Wow.exe yok. WoW Forever'ın _forever_ klasörünü seç.", Text, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }
        cfg.WowDir = dir;
        cfg.Save();
        AppendLog("Oyun klasörü: " + dir, Muted);
        RefreshStatus();
    }

    void OnAddon(object sender, EventArgs e)
    {
        try
        {
            Kurulum.InstallAddon(cfg.WowDir, kopru, cfg);
            AppendLog($"Addon kuruldu: {Yollar.AddonDir(cfg.WowDir)} (+ {Yollar.Slots} posta kutusu).", Good);
            if (Yollar.IsWowRunning())
                MessageBox.Show(this, "Addon kuruldu. Oyun açık: oyunu tamamen kapatıp yeniden aç, çünkü oyun yeni dosyaları yalnız açılışta görür.", Text, MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            AppendLog("Addon kurulamadı: " + ex.Message, Bad);
        }
        RefreshStatus();
    }

    async void OnVoice(object sender, EventArgs e)
    {
        bool installed = Kurulum.IsVoiceInstalled();
        if (!installed)
        {
            var ok = MessageBox.Show(this,
                "Görünmez gönderim için Windows'a sesi olmayan bir \"ClaudeChat\" konuşma sesi kurulur. " +
                "Oyun soruyu bu sese okutur, ses de metni bu uygulamaya dosya olarak iletir; hoparlörden bir şey çıkmaz.\n\n" +
                "Ses motoru C:\\Program Files\\ClaudeChat klasörüne kopyalanır ve Windows'a tanıtılır. Bunun için bir kez yönetici izni istenecek.\n\nDevam edilsin mi?",
                Text, MessageBoxButtons.YesNo, MessageBoxIcon.Question);
            if (ok != DialogResult.Yes) return;
        }
        busyAction = true;
        RefreshStatus();
        try
        {
            Action step = installed ? Kurulum.UninstallVoice : Kurulum.InstallVoice;
            await Task.Run(step);
            AppendLog(installed ? "Görünmez ses kaldırıldı." : "Görünmez ses kuruldu.", Good);
            if (Yollar.IsWowRunning())
                AppendLog("Oyun açık: yeni sesi görmesi için oyunu yeniden başlat.", Warn);
        }
        catch (OperationCanceledException ex)
        {
            AppendLog(ex.Message, Warn);
        }
        catch (Exception ex)
        {
            AppendLog((installed ? "Ses kaldırılamadı: " : "Ses kurulamadı: ") + ex.Message, Bad);
        }
        busyAction = false;
        RefreshStatus();
    }

    void OnClaude(object sender, EventArgs e)
    {
        if (claude?.Path == null)
        {
            ClaudeIstemci.OpenInstall();
            AppendLog("Claude Code kurulumu ayrı bir pencerede açıldı. Bitince Yenile'ye bas.", Muted);
        }
        else if (!claude.LoggedIn)
        {
            ClaudeIstemci.OpenLogin(claude.Path);
            AppendLog("Claude girişi ayrı bir pencerede açıldı. Bitince Yenile'ye bas.", Muted);
        }
        claude = null;
        RefreshStatus();
        _ = CheckClaude();
    }

    void SettingsChanged()
    {
        cfg.Save();
        try { if (Kurulum.IsAddonComplete(cfg.WowDir)) kopru.Publish(cfg); } catch { }
    }

    async Task RunTest()
    {
        string q = testBox.Text.Trim();
        if (q == "") return;
        testButton.Enabled = false;
        testBox.Enabled = false;
        AppendLog("Test sorusu: " + q, Color.FromArgb(40, 110, 200));
        try
        {
            var req = new Kopru.Request { Question = q, Context = "Test: oyun açık değil, bağlam yok." };
            var a = await ClaudeIstemci.Ask(cfg, Istem.System(), Istem.Prompt(req, cfg));
            var points = Kopru.ExtractPoints(a.Text, out string clean);
            AppendLog($"Cevap ({a.Seconds:0} sn, {a.Model}): {Kopru.Format(clean, cfg.Ascii).Replace("||", "|")}", Color.FromArgb(150, 80, 40));
            if (points.Count > 0)
                AppendLog("Harita noktaları: " + string.Join("; ", points.Select(p =>
                    string.Format(System.Globalization.CultureInfo.InvariantCulture, "{0} ({1} {2:0.#}, {3:0.#})", p.Label, p.Map, p.X, p.Y))), Muted);
        }
        catch (Exception e)
        {
            AppendLog("Hata: " + e.Message, Bad);
        }
        testButton.Enabled = true;
        testBox.Enabled = true;
        testBox.Clear();
        testBox.Focus();
    }

    void EditSystemPrompt()
    {
        using var dlg = new Form
        {
            Text = "Claude'un talimatı (sistem istemi)", Size = new Size(760, 560), StartPosition = FormStartPosition.CenterParent,
            Font = Font, Icon = appIcon, MinimizeBox = false,
        };
        var box = new TextBox { Multiline = true, ScrollBars = ScrollBars.Vertical, Dock = DockStyle.Fill, Text = Istem.System().Replace("\r\n", "\n").Replace("\n", "\r\n"), AcceptsReturn = true };
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, FlowDirection = FlowDirection.RightToLeft, AutoSize = true, Padding = new Padding(6) };
        var save = new Button { Text = "Kaydet", AutoSize = true, DialogResult = DialogResult.OK };
        var cancel = new Button { Text = "Vazgeç", AutoSize = true, DialogResult = DialogResult.Cancel };
        var reset = new Button { Text = "Varsayılana dön", AutoSize = true };
        reset.Click += (_, _) => box.Text = Istem.DefaultSystem.Replace("\r\n", "\n").Replace("\n", "\r\n");
        buttons.Controls.AddRange(new Control[] { save, cancel, reset });
        dlg.Controls.Add(box);
        dlg.Controls.Add(buttons);
        dlg.AcceptButton = null;
        dlg.CancelButton = cancel;
        if (dlg.ShowDialog(this) != DialogResult.OK) return;
        Dosya.WriteAtomic(Yollar.SystemPromptFile, box.Text);
        AppendLog("Sistem istemi kaydedildi.", Muted);
    }

    OturumPenceresi sessionsWindow;

    void OpenSessions()
    {
        if (sessionsWindow == null || sessionsWindow.IsDisposed)
            sessionsWindow = new OturumPenceresi(appIcon, chat => kopru.OpenOnPc(chat)) { StartPosition = FormStartPosition.CenterParent };
        sessionsWindow.Show(this);
        sessionsWindow.Activate();
    }

    void OpenHistory()
    {
        if (historyWindow == null || historyWindow.IsDisposed)
        {
            historyWindow = new GecmisPenceresi(appIcon) { StartPosition = FormStartPosition.Manual };
            var area = Screen.FromControl(this).WorkingArea;
            int x = Left + (Width - historyWindow.Width) / 2, y = Top + (Height - historyWindow.Height) / 2;
            historyWindow.Location = new Point(
                Math.Max(area.Left, Math.Min(x, area.Right - historyWindow.Width)),
                Math.Max(area.Top, Math.Min(y, area.Bottom - historyWindow.Height)));
            historyWindow.Show();
        }
        else
        {
            historyWindow.Reload();
            if (historyWindow.WindowState == FormWindowState.Minimized) historyWindow.WindowState = FormWindowState.Normal;
            historyWindow.Activate();
        }
    }

    // Sesler arka planda okunur; liste gelince kutu doldurulur.
    async void LoadSpeechVoices()
    {
        try
        {
            speechVoices = await Okuyucu.VoicesAsync();
        }
        catch (Exception e)
        {
            AppendLog("Konuşma sesleri okunamadı: " + e.Message, Warn);
            return;
        }
        if (IsDisposed) return;
        fillingVoices = true;
        speechVoiceBox.BeginUpdate();
        speechVoiceBox.Items.Clear();
        speechVoiceBox.Items.Add(AutoVoice);
        foreach (var v in speechVoices) speechVoiceBox.Items.Add(v.Description);
        int i = string.IsNullOrEmpty(cfg.SpeechVoice) ? -1 :
            speechVoices.ToList().FindIndex(v => v.Id.Equals(cfg.SpeechVoice, StringComparison.OrdinalIgnoreCase));
        speechVoiceBox.SelectedIndex = i + 1; // kayıtlı ses artık yoksa ayar korunur, "Otomatik" görünür
        speechVoiceBox.EndUpdate();
        fillingVoices = false;
        if (speechVoices.Count == 0) AppendLog("Windows'ta okumaya uygun bir konuşma sesi bulunamadı.", Warn);
    }

    static void OpenFolder(string dir)
    {
        Directory.CreateDirectory(dir);
        Process.Start(new ProcessStartInfo("explorer.exe", $"\"{dir}\"") { UseShellExecute = true });
    }

    // ---- Kayıt --------------------------------------------------------------

    void AppendLog(string text, Color color)
    {
        string line = $"{DateTime.Now:HH:mm:ss}  {text}";
        try
        {
            var fi = new FileInfo(Yollar.LogFile);
            if (fi.Exists && fi.Length > 1_000_000) fi.Delete();
            File.AppendAllText(Yollar.LogFile, $"{DateTime.Now:yyyy-MM-dd} {line}{Environment.NewLine}");
        }
        catch { }
        if (logBox.TextLength > 200_000) logBox.Clear();
        logBox.SelectionStart = logBox.TextLength;
        logBox.SelectionLength = 0;
        logBox.SelectionColor = color;
        logBox.AppendText(line + Environment.NewLine);
        logBox.SelectionColor = logBox.ForeColor;
        logBox.ScrollToCaret();
    }

    void RunOnUi(Action action)
    {
        if (IsDisposed) return;
        if (InvokeRequired)
        {
            try { BeginInvoke(action); } catch { }
        }
        else
        {
            action();
        }
    }

    // ---- Pano yedeği ----------------------------------------------------------

    [DllImport("user32.dll", SetLastError = true)]
    static extern bool AddClipboardFormatListener(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    static extern bool RemoveClipboardFormatListener(IntPtr hwnd);

    const int WM_CLIPBOARDUPDATE = 0x031D;

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        AddClipboardFormatListener(Handle);
    }

    protected override void OnHandleDestroyed(EventArgs e)
    {
        RemoveClipboardFormatListener(Handle);
        base.OnHandleDestroyed(e);
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == WM_CLIPBOARDUPDATE) OnClipboard();
        base.WndProc(ref m);
    }

    // Görünmez ses kurulu değilken oyuncu soruyu Ctrl+C ile kopyalar.
    void OnClipboard()
    {
        try
        {
            if (!Clipboard.ContainsText()) return;
            string text = Clipboard.GetText();
            if (!text.StartsWith("CLCH:", StringComparison.Ordinal)) return;
            if (kopru.Feed(text, "pano"))
            {
                try { Clipboard.Clear(); } catch { } // uzun soru metni panoda kalmasın
            }
        }
        catch { /* pano o an başka programda */ }
    }

    // ---- Tepsi ve pencere -----------------------------------------------------

    protected override void SetVisibleCore(bool value)
    {
        if (!allowShow)
        {
            value = false;
            if (!IsHandleCreated) CreateHandle();
        }
        base.SetVisibleCore(value);
    }

    public void ShowFromTray()
    {
        allowShow = true;
        Show();
        if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
        Activate();
        RefreshStatus();
    }

    void ExitApp()
    {
        exiting = true;
        Close();
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!exiting && cfg.KeepInTray && e.CloseReason == CloseReason.UserClosing)
        {
            e.Cancel = true;
            Hide();
            if (!trayTipShown)
            {
                trayTipShown = true;
                tray.ShowBalloonTip(4000, "Claude WoW Köprüsü", "Tepside çalışmaya devam ediyor. Kapatmak için simgeye sağ tıklayıp Çıkış'ı seç.", ToolTipIcon.Info);
            }
            return;
        }
        base.OnFormClosing(e);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        refreshTimer.Stop();
        kopru.Dispose();
        tray.Visible = false;
        tray.Dispose();
        base.OnFormClosed(e);
    }

    // Turuncu daire içinde "C". Ayrıca kısayollar için simge.ico olarak yazılır.
    static Icon MakeIcon()
    {
        using var bmp = new Bitmap(64, 64);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            g.Clear(Color.Transparent);
            using var brush = new SolidBrush(Accent);
            g.FillEllipse(brush, 2, 2, 60, 60);
            using var font = new Font("Segoe UI", 34, FontStyle.Bold, GraphicsUnit.Pixel);
            using var sf = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
            g.DrawString("C", font, Brushes.White, new RectangleF(0, 1, 64, 64), sf);
        }
        try
        {
            using var png = new MemoryStream();
            bmp.Save(png, ImageFormat.Png);
            byte[] data = png.ToArray();
            using var ico = new MemoryStream();
            using var w = new BinaryWriter(ico);
            w.Write((short)0); w.Write((short)1); w.Write((short)1);
            w.Write((byte)64); w.Write((byte)64); w.Write((byte)0); w.Write((byte)0);
            w.Write((short)1); w.Write((short)32); w.Write(data.Length); w.Write(22);
            w.Write(data);
            w.Flush();
            File.WriteAllBytes(Yollar.IconFile, ico.ToArray());
        }
        catch { }
        return Icon.FromHandle(bmp.GetHicon());
    }
}
