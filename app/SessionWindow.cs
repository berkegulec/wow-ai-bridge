namespace WowAiBridge;

// Hafızası açık oyun sohbetlerinin Claude oturumları: ad, soru sayısı, son kullanım.
// "Bilgisayarda aç" (Open on PC) oturumun bir kopyasını görünür bir pencerede Claude Code'da açar;
// "Unut" (Forget) yalnız eşleşmeyi siler (o sohbetin bir sonraki sorusu yeni oturumla başlar).
class SessionWindow : Form
{
    readonly ListView list;
    readonly Action<string> open;

    public SessionWindow(Icon icon, Action<string> open)
    {
        this.open = open;
        Text = Locale.T("Claude oturumları", "Claude sessions");
        if (icon != null) Icon = icon;
        Size = new Size(620, 380);
        MinimumSize = new Size(480, 260);
        Font = new Font("Segoe UI", 9.5f);

        list = new ListView
        {
            Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true, MultiSelect = false, HideSelection = false,
        };
        list.Columns.Add(Locale.T("Oyundaki sohbet", "In-game chat"), 300);
        list.Columns.Add(Locale.T("Soru", "Questions"), 70, HorizontalAlignment.Right);
        list.Columns.Add(Locale.T("Son kullanım", "Last used"), 140);
        list.DoubleClick += (_, _) => OpenSelected();

        var info = new Label
        {
            Dock = DockStyle.Top, AutoSize = false, Height = 38, Padding = new Padding(8, 6, 8, 0),
            Text = Locale.T("Hafızası açık her oyun sohbeti burada bir Claude oturumudur. \"Bilgisayarda aç\" bir kopyasını Claude Code'da açar; oyundaki sohbet kendi oturumunda devam eder.",
                "Each in-game chat with memory on is a Claude session here. \"Open on PC\" opens a copy in Claude Code; the in-game chat goes on in its own session."),
        };
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, FlowDirection = FlowDirection.RightToLeft, AutoSize = true, Padding = new Padding(6) };
        var close = new Button { Text = Locale.T("Kapat", "Close"), AutoSize = true };
        close.Click += (_, _) => Close();
        var forget = new Button { Text = Locale.T("Unut", "Forget"), AutoSize = true };
        forget.Click += (_, _) => ForgetSelected();
        var openButton = new Button { Text = Locale.T("Bilgisayarda aç", "Open on PC"), AutoSize = true };
        openButton.Click += (_, _) => OpenSelected();
        buttons.Controls.AddRange(new Control[] { close, forget, openButton });

        Controls.Add(list);
        Controls.Add(info);
        Controls.Add(buttons);
        Activated += (_, _) => Fill();
    }

    void Fill()
    {
        string selected = list.SelectedItems.Count > 0 ? (string)list.SelectedItems[0].Tag : null;
        list.BeginUpdate();
        list.Items.Clear();
        foreach (var (chat, k) in Sessions.All())
        {
            var item = new ListViewItem(string.IsNullOrWhiteSpace(k.Name) ? Locale.T("(adsız sohbet)", "(untitled chat)") : k.Name) { Tag = chat };
            item.SubItems.Add(k.Turns.ToString());
            item.SubItems.Add(k.Used.ToLocalTime().ToString(Locale.En ? "yyyy-MM-dd HH:mm" : "dd.MM.yyyy HH:mm"));
            list.Items.Add(item);
            if (chat == selected) item.Selected = true;
        }
        list.EndUpdate();
    }

    string Selected() => list.SelectedItems.Count > 0 ? (string)list.SelectedItems[0].Tag : null;

    void OpenSelected()
    {
        string chat = Selected();
        if (chat != null) open(chat);
    }

    void ForgetSelected()
    {
        string chat = Selected();
        if (chat == null) return;
        Sessions.Remove(chat);
        Fill();
    }
}
