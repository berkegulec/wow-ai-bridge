using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace WowAiBridge;

// Uygulamanın penceresi: durum, Claude ayarları, etkinlik kaydı ve tepsi simgesi.
class MainWindow : Form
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

    readonly AppSettings cfg;
    readonly Bridge bridge;
    readonly NotifyIcon tray;
    readonly Icon appIcon;
    readonly System.Windows.Forms.Timer refreshTimer;
    bool allowShow, exiting, trayTipShown, busyAction;
    ClaudeClient.Status claude;
    DateTime claudeCheckedAt = DateTime.MinValue;
    string lastAnswerInfo;

    Row rowWow, rowAddon, rowVoice, rowClaude, rowGame;
    ComboBox modelBox, lengthBox, compactBox, speechVoiceBox;
    CheckBox webBox, asciiBox, autoStartBox, trayBox, readAloudBox;
    RichTextBox logBox;
    TextBox testBox;
    Button testButton;
    HistoryWindow historyWindow;
    IReadOnlyList<Speech.Voice> speechVoices = Array.Empty<Speech.Voice>();
    bool fillingVoices;
    // Otomatik ses: cevabın diline uyan ses (Türkçe cevaba Türkçe, İngilizceye İngilizce).
    static string AutoVoice => Locale.T("Otomatik (cevabın diline göre)", "Automatic (matches the answer language)");
    // Dil seçenekleri, sırası kutudakiyle aynı.
    static readonly string[] LanguageKeys = { "auto", "tr", "en" };
    ComboBox languageBox;

    // snapshot: yalnız görünüş için (--snapshot): köprü başlamaz, kayıt dosyasına yazılmaz,
    // Etkinlik'e örnek satırlar konur. Asıl uygulama açıkken oyunun sorusunu kapmasın.
    readonly bool snapshot;

    public MainWindow(bool startHidden, bool snapshot = false)
    {
        this.snapshot = snapshot;
        allowShow = !startHidden;
        Directory.CreateDirectory(Paths.DataDir);
        cfg = AppSettings.Load();
        if (!Paths.IsWowDir(cfg.WowDir))
        {
            cfg.WowDir = Paths.DetectWow();
            cfg.Save();
        }

        appIcon = MakeIcon();
        Text = "WoW AI Bridge";
        Icon = appIcon;
        Font = new Font("Segoe UI", 9.5f);
        AutoScaleMode = AutoScaleMode.Dpi;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(820, 640);
        MinimumSize = new Size(640, 480);

        BuildUi();

        tray = new NotifyIcon { Icon = appIcon, Text = "WoW AI Bridge", Visible = true };
        var menu = new ContextMenuStrip();
        menu.Items.Add(Locale.T("Pencereyi aç", "Open window"), null, (_, _) => ShowFromTray());
        menu.Items.Add(Locale.T("Sesli okumayı durdur", "Stop reading aloud"), null, (_, _) => Speech.Stop());
        menu.Items.Add(Locale.T("Çıkış", "Exit"), null, (_, _) => ExitApp());
        tray.ContextMenuStrip = menu;
        tray.DoubleClick += (_, _) => ShowFromTray();

        bridge = new Bridge(() => cfg, s => RunOnUi(() => AppendLog(s, Muted)));
        bridge.Received += r => RunOnUi(() =>
        {
            AppendLog(r.Question, Color.FromArgb(30, 30, 30), LogTag.In, r.Source == "pano" ? Locale.T("pano", "clipboard") : Locale.T("ses", "voice"));
            RefreshStatus();
        });
        bridge.Answered += a => RunOnUi(() =>
        {
            lastAnswerInfo = a.Ok ? Locale.T($"son cevap {a.At:HH:mm} · {a.Seconds:0} sn", $"last answer {a.At:HH:mm} · {a.Seconds:0} s")
                : Locale.T($"son soru {a.At:HH:mm} · hata", $"last question {a.At:HH:mm} · error");
            if (a.Ok) AppendLog(a.Answer.Replace("||", "|"), Color.FromArgb(30, 30, 30), LogTag.Out, $"{a.Seconds:0} {Locale.T("sn", "s")} · {a.Model}" + ContextNote(a.Context));
            else AppendLog(a.Answer, Bad, LogTag.Error);
            RefreshStatus();
        });
        if (!snapshot) bridge.Start();
        LoadSpeechVoices();

        refreshTimer = new System.Windows.Forms.Timer { Interval = 4000 };
        refreshTimer.Tick += (_, _) => RefreshStatus();
        refreshTimer.Start();

        if (!IsHandleCreated) CreateHandle(); // tepside başlasa da pano dinlensin
        AppendLog(Locale.T("Uygulama başladı. Oyundaki sorular buraya düşer.", "App started. Questions from the game show up here."), Muted);
        if (snapshot)
        {
            AppendLog(Locale.T("Hogger nerede?", "Where is Hogger?"), Color.FromArgb(30, 30, 30), LogTag.In, Locale.T("ses", "voice"));
            AppendLog(Locale.T("Elwynn Forest'ın güneybatısında, Westbrook Garrison'un güneyinde (25.5, 77.8).",
                "In southwest Elwynn Forest, south of Westbrook Garrison (25.5, 77.8)."), Color.FromArgb(30, 30, 30), LogTag.Out, Locale.T("9 sn", "9 s") + " · Claude Sonnet 5.5" + ContextNote(24300));
            AppendLog(Locale.T("Farm için skilleri 1-2-3-4 diye diz", "Put my farming skills on 1-2-3-4"), Color.FromArgb(30, 30, 30), LogTag.Test, Locale.T("uygulamadan", "from the app"));
            AppendLog(Locale.T("Claude 6 dakikada cevap vermedi.", "Claude did not answer in 6 minutes."), Bad, LogTag.Error);
        }
        RefreshStatus();
        _ = CheckClaude();
    }

    // ---- Arayüz -------------------------------------------------------------

    Form settingsForm;

    void OpenSettings()
    {
        if (settingsForm.Visible) { settingsForm.Activate(); return; }
        settingsForm.Show(this);
    }

    // --snapshot: Oturumlar penceresini ekrana getirmeden çizer (kayıtlı oturumlarla).
    public void SnapshotSessions(string png)
    {
        using var w = new SessionWindow(appIcon, _ => { }, _ => false, () => cfg.CompactAt) { StartPosition = FormStartPosition.Manual, Location = new Point(-5000, -5000), ShowInTaskbar = false };
        w.Show(this);
        w.Activate();
        for (int i = 0; i < 20; i++) { Application.DoEvents(); Thread.Sleep(20); }
        using var bmp = new Bitmap(w.Width, w.Height);
        w.DrawToBitmap(bmp, new Rectangle(Point.Empty, w.Size));
        bmp.Save(png, System.Drawing.Imaging.ImageFormat.Png);
        w.Close();
    }

    // --snapshot: ayarlar penceresini de ekrana getirmeden çizer.
    public void SnapshotSettings(string png)
    {
        settingsForm.StartPosition = FormStartPosition.Manual;
        settingsForm.Location = new Point(-5000, -5000);
        settingsForm.Show(this);
        for (int i = 0; i < 20; i++) { Application.DoEvents(); Thread.Sleep(20); }
        using var bmp = new Bitmap(settingsForm.Width, settingsForm.Height);
        settingsForm.DrawToBitmap(bmp, new Rectangle(Point.Empty, settingsForm.Size));
        bmp.Save(png, System.Drawing.Imaging.ImageFormat.Png);
        settingsForm.Hide();
    }

    void BuildUi()
    {
        var root = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, Padding = new Padding(14, 10, 14, 12) };
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        // Ayarlar (Claude ve uygulama) kendi penceresinde; ana pencerede durum ve etkinlik kalır.
        var settingsRoot = new TableLayoutPanel { AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, ColumnCount = 1, Padding = new Padding(14, 10, 14, 12) };
        Controls.Add(root);

        // Başlık
        var header = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, Dock = DockStyle.Fill, WrapContents = false, Margin = new Padding(0, 0, 0, 6) };
        header.Controls.Add(new Label { Text = "WoW AI Bridge", Font = new Font("Segoe UI Semibold", 16f), ForeColor = Accent, AutoSize = true, Margin = new Padding(0) });
        header.Controls.Add(new Label
        {
            Text = Locale.T("Oyundaki AI Sohbet addon'unun bilgisayar tarafı: açık kaldıkça soruları yapay zekaya iletir, cevabı oyuna koyar.",
                "The PC side of the in-game AI Chat addon: while it runs, it passes your questions to the AI and puts the answers into the game."),
            ForeColor = Muted, AutoSize = true, MaximumSize = new Size(760, 0), Margin = new Padding(2, 2, 0, 0),
        });
        header.Controls.Add(CreditsLabel(new Padding(2, 2, 0, 0)));
        root.Controls.Add(header);

        // Durum
        var statusGrid = Grid(4);
        statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 22));
        statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 150));
        statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        rowWow = AddRow(statusGrid, Locale.T("Oyun klasörü", "Game folder"), Locale.T("Değiştir…", "Change…"), OnWowFolder);
        rowAddon = AddRow(statusGrid, "Addon", Locale.T("Kur", "Install addon"), OnAddon);
        rowVoice = AddRow(statusGrid, Locale.T("Görünmez gönderim", "Silent sending"), Locale.T("Kur", "Install"), OnVoice);
        rowClaude = AddRow(statusGrid, "Claude Code", Locale.T("Yenile", "Refresh"), OnClaude);
        rowGame = AddRow(statusGrid, Locale.T("Oyun bağlantısı", "Game link"), Locale.T("Kayıtlar", "Logs"), (_, _) => OpenFolder(Paths.DataDir));
        root.Controls.Add(Group(Locale.T("Durum", "Status"), statusGrid));

        // Claude ayarları
        var settings = Grid(3);
        settings.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 150));
        settings.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        settings.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

        modelBox = Combo(AppSettings.Models.Select(m => m.Label), Array.FindIndex(AppSettings.Models, m => m.Key == (cfg.Model ?? "")));
        modelBox.SelectedIndexChanged += (_, _) => { cfg.Model = AppSettings.Models[modelBox.SelectedIndex].Key; SettingsChanged(); };
        AddSetting(settings, "Model", modelBox);

        lengthBox = Combo(AppSettings.Lengths.Select(m => m.Label), Array.FindIndex(AppSettings.Lengths, m => m.Key == cfg.Length));
        lengthBox.SelectedIndexChanged += (_, _) => { cfg.Length = AppSettings.Lengths[lengthBox.SelectedIndex].Key; SettingsChanged(); };
        AddSetting(settings, Locale.T("Cevap uzunluğu", "Answer length"), lengthBox);

        webBox = Check(Locale.T("Forever'a özgü yeni içerik için web'de ara (Wowhead, wiki). Cevaplar biraz daha geç gelir.",
            "Search the web for new Forever-only content (Wowhead, wiki). Answers take a little longer."), cfg.Web);
        webBox.CheckedChanged += (_, _) => { cfg.Web = webBox.Checked; SettingsChanged(); };
        AddSetting(settings, Locale.T("Web araması", "Web search"), webBox);

        asciiBox = Check(Locale.T("Türkçe harfleri sadeleştir (ğ → g, ş → s, ı → i). Oyunda harfler kutu gibi görünürse aç.",
            "Simplify Turkish letters (ğ → g, ş → s, ı → i). Turn on if letters show up as boxes in the game."), cfg.Ascii);
        asciiBox.CheckedChanged += (_, _) => { cfg.Ascii = asciiBox.Checked; SettingsChanged(); };
        AddSetting(settings, Locale.T("Harfler", "Letters"), asciiBox);

        var speech = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0) };
        readAloudBox = Check(Locale.T("Cevapları sesli oku", "Read answers aloud"), cfg.ReadAloud);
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
        var tryVoice = new Button { Text = Locale.T("Dene", "Try"), AutoSize = true, Margin = new Padding(6, 2, 0, 2) };
        tryVoice.Click += (_, _) => Speech.Speak(Speech.Sample, cfg, e => RunOnUi(() => AppendLog(Locale.T("Sesli okunamadı: ", "Could not read aloud: ") + e, Bad)), Locale.Code);
        var stopVoice = new Button { Text = Locale.T("Durdur", "Stop"), AutoSize = true, Margin = new Padding(6, 2, 0, 2) };
        stopVoice.Click += (_, _) => Speech.Stop();
        speech.Controls.AddRange(new Control[] { readAloudBox, speechVoiceBox, tryVoice, stopVoice });
        AddSetting(settings, Locale.T("Sesli okuma", "Reading aloud"), speech);

        var promptButton = new Button { Text = Locale.T("Sistem istemini düzenle…", "Edit the system prompt…"), AutoSize = true };
        promptButton.Click += (_, _) => EditSystemPrompt();
        AddSetting(settings, Locale.T("Claude'un talimatı", "Claude's instructions"), promptButton);

        compactBox = Combo(AppSettings.CompactLevels.Select(m => m.Label), Array.FindIndex(AppSettings.CompactLevels, m => m.Key == cfg.CompactAt));
        compactBox.SelectedIndexChanged += (_, _) => { cfg.CompactAt = AppSettings.CompactLevels[compactBox.SelectedIndex].Key; SettingsChanged(); };
        AddSetting(settings, Locale.T("Hafıza özeti", "Memory summary"), compactBox);
        settingsRoot.Controls.Add(Group(Locale.T("Claude ayarları", "Claude settings"), settings));

        // Uygulama
        var appFlow = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, Dock = DockStyle.Fill, WrapContents = false };
        // Arayüz dili: iki dilde yazılı, yanlış dil seçilse de bulunur. Cevap dili oyundaki seçime uyar.
        var languageRow = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 0, 0, 2) };
        languageRow.Controls.Add(new Label { Text = "Dil / Language", AutoSize = true, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 7, 10, 3) });
        languageBox = Combo(new[] { Locale.T("Otomatik (Windows'un dili)", "Automatic (Windows language)"), "Türkçe", "English" },
            Array.IndexOf(LanguageKeys, (cfg.Language ?? "auto").Trim().ToLowerInvariant()));
        languageBox.Width = 240;
        languageBox.SelectedIndexChanged += (_, _) => OnLanguage(); // ilk seçimden sonra bağlanır: açılışta kayıt yapılmaz
        languageRow.Controls.Add(languageBox);
        appFlow.Controls.Add(languageRow);
        autoStartBox = Check(Locale.T("Windows açılınca başlat (sistem tepsisinde, pencere açılmadan)",
            "Start with Windows (in the system tray, without opening the window)"), Installer.AutoStart);
        autoStartBox.CheckedChanged += (_, _) =>
        {
            try { Installer.AutoStart = autoStartBox.Checked; }
            catch (Exception e) { AppendLog(Locale.T("Windows açılışı ayarlanamadı: ", "Could not set Windows startup: ") + e.Message, Bad); }
        };
        trayBox = Check(Locale.T("Pencereyi kapatınca sistem tepsisinde çalışmaya devam et", "Keep running in the system tray when the window is closed"), cfg.KeepInTray);
        trayBox.CheckedChanged += (_, _) => { cfg.KeepInTray = trayBox.Checked; cfg.Save(); };
        appFlow.Controls.Add(autoStartBox);
        appFlow.Controls.Add(trayBox);
        settingsRoot.Controls.Add(Group(Locale.T("Uygulama", "App"), appFlow));
        settingsRoot.Controls.Add(CreditsLabel(new Padding(6, 2, 0, 4)));
        settingsForm = new Form
        {
            Text = Locale.T("Ayarlar · WoW AI Bridge", "Settings · WoW AI Bridge"), Icon = appIcon, Font = Font, ShowInTaskbar = false, StartPosition = FormStartPosition.CenterParent,
            FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false,
            AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, BackColor = BackColor,
        };
        settingsForm.Controls.Add(settingsRoot);
        settingsForm.FormClosing += (_, e) =>
        {
            if (e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; settingsForm.Hide(); }
        };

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
        testBox = new TextBox
        {
            Dock = DockStyle.Fill, Margin = new Padding(0, 6, 6, 0),
            PlaceholderText = Locale.T("Oyunu açmadan dene: bir soru yaz (ör. Hogger nerede?)", "Try without the game: type a question (e.g. Where is Hogger?)"),
        };
        testBox.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; _ = RunTest(); } };
        testButton = new Button { Text = Locale.T("Claude'a sor", "Ask Claude"), AutoSize = true, Margin = new Padding(0, 5, 0, 0) };
        testButton.Click += (_, _) => _ = RunTest();
        var historyButton = new Button { Text = Locale.T("Geçmiş", "History"), AutoSize = true, Margin = new Padding(6, 5, 0, 0) };
        historyButton.Click += (_, _) => OpenHistory();
        var sessionsButton = new Button { Text = Locale.T("Oturumlar", "Sessions"), AutoSize = true, Margin = new Padding(6, 5, 0, 0) };
        sessionsButton.Click += (_, _) => OpenSessions();
        var settingsButton = new Button { Text = Locale.T("Ayarlar", "Settings"), AutoSize = true, Margin = new Padding(6, 5, 0, 0) };
        settingsButton.Click += (_, _) => OpenSettings();
        var historyButtons = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = Padding.Empty };
        historyButtons.Controls.AddRange(new Control[] { historyButton, sessionsButton, settingsButton });
        activity.Controls.Add(testBox, 0, 1);
        activity.Controls.Add(testButton, 1, 1);
        activity.Controls.Add(historyButtons, 2, 1);
        var activityGroup = Group(Locale.T("Etkinlik", "Activity"), activity);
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

    // Künye: sürüm, geliştiren (GitHub profili) ve projenin GitHub sayfası. Başlıkta ve
    // ayarlar penceresinin altında aynısı.
    LinkLabel CreditsLabel(Padding margin)
    {
        var credits = new LinkLabel
        {
            Text = Locale.T($"Sürüm {Credits.Version} · Geliştiren: {Credits.Author} · GitHub", $"Version {Credits.Version} · Made by {Credits.Author} · GitHub"),
            ForeColor = Muted, LinkColor = Accent, ActiveLinkColor = Accent, AutoSize = true, Margin = margin,
        };
        credits.Links.Clear();
        credits.Links.Add(credits.Text.IndexOf(Credits.Author), Credits.Author.Length, Credits.AuthorUrl);
        credits.Links.Add(credits.Text.LastIndexOf("GitHub"), "GitHub".Length, Credits.RepoUrl);
        credits.LinkClicked += (_, e) =>
        {
            try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo((string)e.Link.LinkData) { UseShellExecute = true }); }
            catch { }
        };
        return credits;
    }

    // ---- Durum --------------------------------------------------------------

    void RefreshStatus()
    {
        string wow = cfg.WowDir;
        bool hasWow = Paths.IsWowDir(wow);
        Set(rowWow, hasWow ? Good : Bad, hasWow ? wow : Locale.T("WoW Forever klasörü bulunamadı. Değiştir'e basıp _forever_ klasörünü seç.",
            "WoW Forever folder not found. Press Change… and pick the _forever_ folder."), Locale.T("Değiştir…", "Change…"), !busyAction);

        string install = Locale.T("Kur", "Install"), installAddon = Locale.T("Kur", "Install addon"); // oyundaki addon metinleriyle aynı ad
        if (!hasWow)
        {
            Set(rowAddon, Muted, Locale.T("Önce oyun klasörünü seç.", "Pick the game folder first."), installAddon, false);
        }
        else
        {
            string installed = Installer.InstalledAddonVersion(wow);
            string bundled = Installer.BundledAddonVersion;
            if (installed == null)
                Set(rowAddon, Bad, Locale.T("Kurulu değil.", "Not installed."), installAddon, !busyAction);
            else if (installed != bundled)
                Set(rowAddon, Warn, Locale.T($"Eski sürüm ({installed}); yenisi {bundled}.", $"Old version ({installed}); the new one is {bundled}."),
                    Locale.T("Güncelle", "Update"), !busyAction);
            else if (!Installer.IsAddonComplete(wow))
                Set(rowAddon, Warn, Locale.T($"Sürüm {installed}, ama bazı dosyalar eksik.", $"Version {installed}, but some files are missing."),
                    Locale.T("Onar", "Repair"), !busyAction);
            else
                Set(rowAddon, Good, Locale.T($"Kurulu (sürüm {installed}). Kurduktan sonra oyunu bir kez tamamen kapatıp aç.",
                    $"Installed (version {installed}). After installing, fully quit and restart the game once."), Locale.T("Yeniden kur", "Reinstall"), !busyAction);
        }

        var voice = Installer.GetVoiceState();
        if (voice == Installer.VoiceState.Current)
            Set(rowVoice, Good, Locale.T("Kurulu: oyundaki sorular görünmez gönderilir.", "Installed: questions from the game are sent silently."),
                Locale.T("Kaldır", "Remove"), !busyAction);
        else if (voice == Installer.VoiceState.Outdated)
            Set(rowVoice, Warn, Locale.T("Eski sürümü kurulu (çalışıyor). Güncelle bir kez yönetici izni ister.",
                "An older version is installed (it still works). Update asks for administrator permission once."), Locale.T("Güncelle", "Update"), !busyAction);
        else
            Set(rowVoice, Warn, Locale.T("Kurulu değil: oyunda her soruda Ctrl+C gerekir. Kur bir kez yönetici izni ister.",
                "Not installed: every question in the game needs Ctrl+C. Install asks for administrator permission once."), install, !busyAction);

        string refresh = Locale.T("Yenile", "Refresh");
        if (claude == null)
            Set(rowClaude, Muted, Locale.T("Kontrol ediliyor…", "Checking…"), refresh, false);
        else if (claude.Path == null)
            Set(rowClaude, Bad, Locale.T("Claude Code bulunamadı.", "Claude Code was not found."), install, !busyAction);
        else if (!claude.LoggedIn)
            Set(rowClaude, Warn, $"{claude.Version} · {Locale.T("giriş yapılmamış", "not logged in")}{(claude.Error != null ? " (" + claude.Error + ")" : "")}",
                Locale.T("Giriş yap", "Log in"), !busyAction);
        else
            Set(rowClaude, Good, $"{claude.Version} · {Locale.T("giriş yapıldı", "logged in")} ({MethodLabel(claude.Method)})", refresh, !busyAction);

        bool running = Paths.IsWowRunning(hasWow ? wow : null, window: true); // kapanmakta olan oyun sayılmaz
        string game = running ? Locale.T("Oyun açık", "Game running") : Locale.T("Oyun kapalı", "Game closed");
        if (bridge != null && bridge.Busy) game += Locale.T(" · Claude düşünüyor…", " · Claude is thinking…");
        else if (lastAnswerInfo != null) game += " · " + lastAnswerInfo;
        else game += Locale.T(" · henüz soru gelmedi", " · no questions yet");
        Set(rowGame, running ? Good : Muted, game, Locale.T("Kayıtlar", "Logs"));

        if (bridge != null)
        {
            bridge.Reason = claude == null ? null : claude.Path == null ? "problem" : !claude.LoggedIn ? "need-login" : null;
        }
        if (DateTime.Now - claudeCheckedAt > TimeSpan.FromMinutes(10)) _ = CheckClaude();
    }

    static string MethodLabel(string method) => method switch
    {
        "claude.ai" => Locale.T("Claude aboneliği", "Claude subscription"),
        "oauth_token" => Locale.T("Claude aboneliği", "Claude subscription"),
        null => "Claude",
        _ => method,
    };

    async Task CheckClaude()
    {
        claudeCheckedAt = DateTime.Now;
        try
        {
            claude = await ClaudeClient.GetStatus(cfg.ClaudePath);
        }
        catch (Exception e)
        {
            claude = new ClaudeClient.Status(null, null, false, null, e.Message);
        }
        RunOnUi(RefreshStatus);
    }

    // ---- Düğmeler -----------------------------------------------------------

    void OnWowFolder(object sender, EventArgs e)
    {
        using var dlg = new FolderBrowserDialog
        {
            Description = Locale.T("WoW Forever klasörünü seç (içinde Wow.exe olan _forever_ klasörü)", "Pick the WoW Forever folder (the _forever_ folder with Wow.exe in it)"),
            UseDescriptionForTitle = true,
        };
        if (Paths.IsWowDir(cfg.WowDir)) dlg.InitialDirectory = cfg.WowDir;
        if (dlg.ShowDialog(this) != DialogResult.OK) return;
        string dir = dlg.SelectedPath;
        if (!Paths.IsWowDir(dir) && Paths.IsWowDir(Path.Combine(dir, "_forever_"))) dir = Path.Combine(dir, "_forever_");
        if (!Paths.IsWowDir(dir))
        {
            MessageBox.Show(this, Locale.T("Bu klasörde Wow.exe yok. WoW Forever'ın _forever_ klasörünü seç.", "There is no Wow.exe in this folder. Pick WoW Forever's _forever_ folder."),
                Text, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }
        cfg.WowDir = dir;
        cfg.Save();
        AppendLog(Locale.T("Oyun klasörü: ", "Game folder: ") + dir, Muted);
        RefreshStatus();
    }

    void OnAddon(object sender, EventArgs e)
    {
        try
        {
            Installer.InstallAddon(cfg.WowDir, bridge, cfg);
            AppendLog(Locale.T($"Addon kuruldu: {Paths.AddonDir(cfg.WowDir)} (+ {Paths.Slots} posta kutusu).",
                $"Addon installed: {Paths.AddonDir(cfg.WowDir)} (+ {Paths.Slots} mailboxes)."), Good);
            if (Paths.IsWowRunning())
                MessageBox.Show(this, Locale.T("Addon kuruldu. Oyun açık: oyunu tamamen kapatıp yeniden aç, çünkü oyun yeni dosyaları yalnız açılışta görür.",
                    "Addon installed. The game is running: fully quit and restart it, because the game only sees new files at startup."),
                    Text, MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            AppendLog(Locale.T("Addon kurulamadı: ", "Could not install the addon: ") + ex.Message, Bad);
        }
        RefreshStatus();
    }

    async void OnVoice(object sender, EventArgs e)
    {
        var state = Installer.GetVoiceState();
        bool installed = state == Installer.VoiceState.Current;
        bool update = state == Installer.VoiceState.Outdated; // Güncelle: yalnız yönetici izni sorulur
        if (state == Installer.VoiceState.Missing)
        {
            var ok = MessageBox.Show(this, Locale.T(
                "Görünmez gönderim için Windows'a sesi olmayan bir \"ClaudeChat\" konuşma sesi kurulur. " +
                "Oyun soruyu bu sese okutur, ses de metni bu uygulamaya dosya olarak iletir; hoparlörden bir şey çıkmaz.\n\n" +
                "Ses motoru C:\\Program Files\\ClaudeChat klasörüne kopyalanır ve Windows'a tanıtılır. Bunun için bir kez yönetici izni istenecek.\n\nDevam edilsin mi?",
                "For silent sending, a soundless \"ClaudeChat\" speech voice is installed in Windows. " +
                "The game reads the question with this voice, and the voice passes the text to this app as a file; nothing comes out of the speakers.\n\n" +
                "The voice engine is copied to C:\\Program Files\\ClaudeChat and registered with Windows. This asks for administrator permission once.\n\nContinue?"),
                Text, MessageBoxButtons.YesNo, MessageBoxIcon.Question);
            if (ok != DialogResult.Yes) return;
        }
        busyAction = true;
        RefreshStatus();
        try
        {
            Action step = installed ? Installer.UninstallVoice : Installer.InstallVoice;
            await Task.Run(step);
            AppendLog(installed ? Locale.T("Görünmez ses kaldırıldı.", "Silent voice removed.")
                : update ? Locale.T("Görünmez ses güncellendi.", "Silent voice updated.")
                : Locale.T("Görünmez ses kuruldu.", "Silent voice installed."), Good);
            if (Paths.IsWowRunning())
                AppendLog(Locale.T("Oyun açık: yeni sesi görmesi için oyunu yeniden başlat.", "The game is running: restart it so it sees the new voice."), Warn);
        }
        catch (OperationCanceledException ex)
        {
            AppendLog(ex.Message, Warn);
        }
        catch (Exception ex)
        {
            AppendLog((installed ? Locale.T("Ses kaldırılamadı: ", "Could not remove the voice: ") : Locale.T("Ses kurulamadı: ", "Could not install the voice: ")) + ex.Message, Bad);
        }
        busyAction = false;
        RefreshStatus();
    }

    void OnClaude(object sender, EventArgs e)
    {
        if (claude?.Path == null)
        {
            ClaudeClient.OpenInstall();
            AppendLog(Locale.T("Claude Code kurulumu ayrı bir pencerede açıldı. Bitince Yenile'ye bas.", "Claude Code setup opened in a separate window. When it is done, press Refresh."), Muted);
        }
        else if (!claude.LoggedIn)
        {
            ClaudeClient.OpenLogin(claude.Path);
            AppendLog(Locale.T("Claude girişi ayrı bir pencerede açıldı. Bitince Yenile'ye bas.", "Claude login opened in a separate window. When it is done, press Refresh."), Muted);
        }
        claude = null;
        RefreshStatus();
        _ = CheckClaude();
    }

    void SettingsChanged()
    {
        cfg.Save();
        try { if (Installer.IsAddonComplete(cfg.WowDir)) bridge.Publish(cfg); } catch { }
    }

    // Arayüz dili değişti: kaydedilir; görünen dil gerçekten değişiyorsa yeni dilde
    // yeniden başlatma sorulur (pencereler açılışta kurulur, yerinde çevrilmez).
    void OnLanguage()
    {
        int i = languageBox.SelectedIndex;
        if (i < 0 || i >= LanguageKeys.Length || LanguageKeys[i] == cfg.Language) return;
        cfg.Language = LanguageKeys[i];
        cfg.Save();
        bool toEn = Locale.Resolve(cfg.Language);
        if (toEn == Locale.En) return; // ör. Türkçe Windows'ta Otomatik ↔ Türkçe
        string lang = toEn ? "en" : "tr";
        string busy = bridge.Busy ? Locale.T(lang, "\n\nŞu an cevaplanan soru yarıda kalır; oyunda yeniden sorman gerekir.",
            "\n\nThe question being answered now will be dropped; you will need to ask it again in the game.") : "";
        var answer = MessageBox.Show(settingsForm,
            Locale.T(lang, "Dil değişti. Uygulama yeni dille şimdi yeniden başlatılsın mı?", "The language has changed. Restart the app now in the new language?") + busy,
            Text, MessageBoxButtons.YesNo, MessageBoxIcon.Question);
        if (answer == DialogResult.Yes) Restart();
        else AppendLog(Locale.T("Yeni dil, uygulama bir sonraki açılışta geçerli olur.", "The new language takes effect the next time the app starts."), Muted);
    }

    // Aynı exe'yi --restart ile açar ve bu kopyayı kapatır. Yeni kopya tek kopya kilidini
    // eskisi bırakana kadar bekler (Program.Main). Pencere gizliyse yine tepside başlar.
    void Restart()
    {
        try
        {
            var psi = new ProcessStartInfo(Environment.ProcessPath) { UseShellExecute = false, WorkingDirectory = AppContext.BaseDirectory };
            psi.ArgumentList.Add("--restart");
            if (!Visible) psi.ArgumentList.Add("--tray");
            Process.Start(psi);
        }
        catch (Exception e)
        {
            AppendLog(Locale.T("Uygulama yeniden başlatılamadı: ", "Could not restart the app: ") + e.Message, Bad);
            return;
        }
        BeginInvoke(ExitApp); // olay işleyicisi bittikten sonra kapan
    }

    async Task RunTest()
    {
        string q = testBox.Text.Trim();
        if (q == "") return;
        testButton.Enabled = false;
        testBox.Enabled = false;
        AppendLog(q, Color.FromArgb(30, 30, 30), LogTag.Test, Locale.T("uygulamadan", "from the app"));
        try
        {
            // Uygulamadan sorulan deneme sorusunun cevabı arayüz dilinde gelir.
            var req = new Bridge.Request { Question = q, Context = "Test: oyun açık değil, bağlam yok.", Lang = Locale.Code };
            var a = await ClaudeClient.Ask(cfg, Prompts.System(req.Lang), Prompts.Prompt(req, cfg), lang: req.Lang);
            var points = Bridge.ExtractPoints(a.Text, out string clean);
            var follow = Bridge.ExtractFollow(clean, out clean);
            AppendLog(Bridge.Format(clean, cfg.Ascii).Replace("||", "|"), Color.FromArgb(30, 30, 30), LogTag.Out,
                Locale.T($"{a.Seconds:0} sn · {a.Model} · oyuna gitmez", $"{a.Seconds:0} s · {a.Model} · not sent to the game"));
            if (points.Count > 0)
                AppendLog(Locale.T("Harita noktaları: ", "Map points: ") + string.Join("; ", points.Select(p =>
                    string.Format(System.Globalization.CultureInfo.InvariantCulture, "{0} ({1} {2:0.#}, {3:0.#})", p.Label, p.Map, p.X, p.Y))), Muted);
            if (follow.Count > 0)
                AppendLog(Locale.T("Takip soruları: ", "Follow-up questions: ") + string.Join("; ", follow), Muted);
        }
        catch (Exception e)
        {
            AppendLog(e.Message, Bad, LogTag.Error);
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
            Text = Locale.T("Claude'un talimatı (sistem istemi)", "Claude's instructions (system prompt)"), Size = new Size(760, 560), StartPosition = FormStartPosition.CenterParent,
            Font = Font, Icon = appIcon, MinimizeBox = false,
        };
        // Kendi istemi yoksa arayüz dilindeki varsayılan görünür. Kaydedilen istem iki dilde de
        // gider; değiştirilmeden kaydedilen varsayılan kullanıcı istemi sayılmaz (Prompts.System).
        var box = new TextBox { Multiline = true, ScrollBars = ScrollBars.Vertical, Dock = DockStyle.Fill, Text = Prompts.System(Locale.Code).Replace("\r\n", "\n").Replace("\n", "\r\n"), AcceptsReturn = true };
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, FlowDirection = FlowDirection.RightToLeft, AutoSize = true, Padding = new Padding(6) };
        var save = new Button { Text = Locale.T("Kaydet", "Save"), AutoSize = true, DialogResult = DialogResult.OK };
        var cancel = new Button { Text = Locale.T("Vazgeç", "Cancel"), AutoSize = true, DialogResult = DialogResult.Cancel };
        var reset = new Button { Text = Locale.T("Varsayılana dön", "Reset to default"), AutoSize = true };
        reset.Click += (_, _) => box.Text = Prompts.DefaultSystemFor(Locale.Code).Replace("\r\n", "\n").Replace("\n", "\r\n");
        buttons.Controls.AddRange(new Control[] { save, cancel, reset });
        dlg.Controls.Add(box);
        dlg.Controls.Add(buttons);
        dlg.AcceptButton = null;
        dlg.CancelButton = cancel;
        if (dlg.ShowDialog(this) != DialogResult.OK) return;
        FileUtil.WriteAtomic(Paths.SystemPromptFile, box.Text);
        AppendLog(Locale.T("Sistem istemi kaydedildi.", "System prompt saved."), Muted);
    }

    SessionWindow sessionsWindow;

    // Etkinlik'teki cevabın yanında: hafızalı sohbetin bağlamı ve özet sınırı ("bağlam 82 / 150 bin").
    string ContextNote(int context)
    {
        if (context <= 0) return "";
        string size = Compactor.Size(context);
        if (cfg.CompactAt > 0)
        {
            string limit = Compactor.Size(cfg.CompactAt);
            string unit = Locale.En ? "k" : " bin";
            if (size.EndsWith(unit) && limit.EndsWith(unit)) size = size[..^unit.Length] + " / " + limit;
            else size += " / " + limit;
        }
        return " · " + Locale.T("bağlam ", "context ") + size;
    }

    void OpenSessions()
    {
        if (sessionsWindow == null || sessionsWindow.IsDisposed)
            sessionsWindow = new SessionWindow(appIcon, chat => bridge.OpenOnPc(chat), chat => bridge.CompactNow(chat), () => cfg.CompactAt)
                { StartPosition = FormStartPosition.CenterParent };
        sessionsWindow.Show(this);
        sessionsWindow.Activate();
    }

    void OpenHistory()
    {
        if (historyWindow == null || historyWindow.IsDisposed)
        {
            historyWindow = new HistoryWindow(appIcon) { StartPosition = FormStartPosition.Manual };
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
            speechVoices = await Speech.VoicesAsync();
        }
        catch (Exception e)
        {
            AppendLog(Locale.T("Konuşma sesleri okunamadı: ", "Could not read the speech voices: ") + e.Message, Warn);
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
        if (speechVoices.Count == 0) AppendLog(Locale.T("Windows'ta okumaya uygun bir konuşma sesi bulunamadı.", "No speech voice suitable for reading was found in Windows."), Warn);
    }

    static void OpenFolder(string dir)
    {
        Directory.CreateDirectory(dir);
        Process.Start(new ProcessStartInfo("explorer.exe", $"\"{dir}\"") { UseShellExecute = true });
    }

    // ---- Kayıt --------------------------------------------------------------

    // Etkinlik satırı etiketi: oyundan gelen soru, oyuna giden cevap, uygulamadan deneme, hata.
    enum LogTag { None, In, Out, Test, Error }

    // Etiket arayüz dilinde; kayıt dosyasına da aynı etiketle yazılır.
    static (string Text, Color Back) TagOf(LogTag tag) => tag switch
    {
        LogTag.In => (Locale.T("GELEN", "IN"), Color.FromArgb(52, 120, 210)),
        LogTag.Out => (Locale.T("GİDEN", "OUT"), Color.FromArgb(46, 150, 90)),
        LogTag.Test => ("TEST", Color.FromArgb(130, 90, 190)),
        LogTag.Error => (Locale.T("HATA", "ERROR"), Color.FromArgb(200, 60, 60)),
        _ => ("", Color.Empty),
    };

    Font tagFont, noteFont;

    // detail: etiketin yanında sönük ek bilgi (ses/pano, süre ve model).
    void AppendLog(string text, Color color, LogTag tag = LogTag.None, string detail = null)
    {
        var (tagText, tagBack) = TagOf(tag);
        string time = $"{DateTime.Now:HH:mm:ss}";
        try
        {
            var fi = new FileInfo(Paths.LogFile);
            if (fi.Exists && fi.Length > 1_000_000) fi.Delete();
            string head = tag == LogTag.None ? "" : tagText + (detail != null ? $" ({detail})" : "") + ": ";
            if (!snapshot) File.AppendAllText(Paths.LogFile, $"{DateTime.Now:yyyy-MM-dd} {time}  {head}{text}{Environment.NewLine}");
        }
        catch { }
        if (logBox.TextLength > 200_000) logBox.Clear();
        tagFont ??= new Font(logBox.Font.FontFamily, logBox.Font.Size - 1.5f, FontStyle.Bold);
        noteFont ??= new Font(logBox.Font.FontFamily, logBox.Font.Size - 1f);
        void Put(string s, Color fore, Color? back = null, Font font = null)
        {
            logBox.SelectionStart = logBox.TextLength;
            logBox.SelectionLength = 0;
            logBox.SelectionColor = fore;
            logBox.SelectionBackColor = back ?? logBox.BackColor;
            logBox.SelectionFont = font ?? logBox.Font;
            logBox.AppendText(s);
        }
        Put(time + "  ", Muted, null, noteFont);
        if (tag != LogTag.None)
        {
            Put(" " + tagText + " ", Color.White, tagBack, tagFont);
            Put(detail != null ? "  " + detail + "\n" : "\n", Muted, null, noteFont);
            Put("    " + text.Replace("\n", "\n    ") + "\n\n", color);
        }
        else
        {
            Put(text + "\n", color);
        }
        logBox.SelectionBackColor = logBox.BackColor;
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
            if (bridge.Feed(text, "pano"))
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
                tray.ShowBalloonTip(4000, "WoW AI Bridge", Locale.T("Tepside çalışmaya devam ediyor. Kapatmak için simgeye sağ tıklayıp Çıkış'ı seç.",
                    "Still running in the tray. To quit, right-click the icon and choose Exit."), ToolTipIcon.Info);
            }
            return;
        }
        base.OnFormClosing(e);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        refreshTimer.Stop();
        bridge.Dispose();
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
            File.WriteAllBytes(Paths.IconFile, ico.ToArray());
        }
        catch { }
        return Icon.FromHandle(bmp.GetHicon());
    }
}
