namespace WowAiBridge;

// Hafızası açık oyun sohbetlerinin Claude oturumları: ad, soru sayısı, bağlam, son kullanım.
// "Bilgisayarda aç" (Open on PC) oturumun bir kopyasını görünür bir pencerede Claude Code'da açar;
// "Şimdi özetle" (Summarize now) oturumu sınırı beklemeden özetler (Compactor);
// "Unut" (Forget) yalnız eşleşmeyi siler (o sohbetin bir sonraki sorusu yeni oturumla başlar).
class SessionWindow : Form
{
    readonly ListView list;
    readonly Action<string> open;
    readonly Func<string, bool> compact;
    readonly Func<int> limit;

    public SessionWindow(Icon icon, Action<string> open, Func<string, bool> compact, Func<int> limit)
    {
        this.open = open;
        this.compact = compact;
        this.limit = limit;
        Text = Locale.T("Claude oturumları", "Claude sessions");
        if (icon != null) Icon = icon;
        Size = new Size(720, 400);
        MinimumSize = new Size(540, 280);
        Font = new Font("Segoe UI", 9.5f);

        list = new ListView
        {
            Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true, MultiSelect = false, HideSelection = false,
        };
        list.Columns.Add(Locale.T("Oyundaki sohbet", "In-game chat"), 270);
        list.Columns.Add(Locale.T("Soru", "Questions"), 70, HorizontalAlignment.Right);
        list.Columns.Add(Locale.T("Bağlam", "Context"), 170);
        list.Columns.Add(Locale.T("Son kullanım", "Last used"), 130);
        list.DoubleClick += (_, _) => OpenSelected();

        var info = new Label
        {
            Dock = DockStyle.Top, AutoSize = false, Height = 76, Padding = new Padding(8, 6, 8, 0),
            Text = Locale.T("Hafızası açık her oyun sohbeti burada bir Claude oturumudur. Bağlam, Claude'un her soruda yeniden okuduğu konuşmanın boyudur; ayardaki sınıra gelince oturum özetlenir, sohbet özetin üstünden devam eder. \"Bilgisayarda aç\" bir kopyasını Claude Code'da açar.",
                "Each in-game chat with memory on is a Claude session here. Context is how much conversation Claude reads again on every question; at the limit in the settings the session is summarized and the chat goes on from the summary. \"Open on PC\" opens a copy in Claude Code."),
        };
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, FlowDirection = FlowDirection.RightToLeft, AutoSize = true, Padding = new Padding(6) };
        var close = new Button { Text = Locale.T("Kapat", "Close"), AutoSize = true };
        close.Click += (_, _) => Close();
        var forget = new Button { Text = Locale.T("Unut", "Forget"), AutoSize = true };
        forget.Click += (_, _) => ForgetSelected();
        var compactButton = new Button { Text = Locale.T("Şimdi özetle", "Summarize now"), AutoSize = true };
        compactButton.Click += (_, _) => CompactSelected();
        var openButton = new Button { Text = Locale.T("Bilgisayarda aç", "Open on PC"), AutoSize = true };
        openButton.Click += (_, _) => OpenSelected();
        buttons.Controls.AddRange(new Control[] { close, forget, compactButton, openButton });

        Controls.Add(list);
        Controls.Add(info);
        Controls.Add(buttons);
        Activated += (_, _) => Fill();

        // Özet başlayınca/bitince ve hafızalı bir soru bitince liste kendini tazeler.
        Action changed = () =>
        {
            try
            {
                if (IsHandleCreated && !IsDisposed) BeginInvoke(new Action(() => { if (Visible) Fill(); }));
            }
            catch (InvalidOperationException) { /* pencere kapanıyor */ }
        };
        Compactor.Changed += changed;
        FormClosed += (_, _) => Compactor.Changed -= changed;
    }

    void Fill()
    {
        string selected = list.SelectedItems.Count > 0 ? (string)list.SelectedItems[0].Tag : null;
        int top = list.TopItem?.Index ?? 0;
        list.BeginUpdate();
        list.Items.Clear();
        foreach (var (chat, k) in Sessions.All())
        {
            if (k.Tokens <= 0 && !Compactor.IsRunning(chat))
            {
                int stored = ClaudeClient.StoredContext(k.Id);
                if (stored > 0) Sessions.SetTokens(chat, k.Id, stored);
            }
            var item = new ListViewItem(string.IsNullOrWhiteSpace(k.Name) ? Locale.T("(adsız sohbet)", "(untitled chat)") : k.Name) { Tag = chat };
            item.SubItems.Add(k.Turns.ToString());
            item.SubItems.Add(ContextText(chat, k));
            item.SubItems.Add(k.Used.ToLocalTime().ToString(Locale.En ? "yyyy-MM-dd HH:mm" : "dd.MM.yyyy HH:mm"));
            list.Items.Add(item);
            if (chat == selected) item.Selected = true;
        }
        list.EndUpdate();
        if (top > 0 && top < list.Items.Count) list.TopItem = list.Items[top];
    }

    // "82 bin / 150 bin", "özetleniyor…", "özet 1,2 bin", eski kayıtta "–".
    string ContextText(string chat, Sessions.Entry k)
    {
        if (Compactor.IsRunning(chat)) return Locale.T("özetleniyor…", "summarizing…");
        if (k.Tokens <= 0) return "–";
        if (k.CompactedAt != null && k.CompactedAt > k.Used) return Locale.T("özet ", "summary ") + Compactor.Size(k.Tokens);
        int at = limit();
        string text = Compactor.Size(k.Tokens) + (at > 0 ? " / " + Compactor.Size(at) : "");
        if (k.Compactions > 0) text += Locale.T($" · {k.Compactions} özet", k.Compactions == 1 ? " · 1 summary" : $" · {k.Compactions} summaries");
        return text;
    }

    string Selected() => list.SelectedItems.Count > 0 ? (string)list.SelectedItems[0].Tag : null;

    void OpenSelected()
    {
        string chat = Selected();
        if (chat != null) open(chat);
    }

    void CompactSelected()
    {
        string chat = Selected();
        if (chat == null) return;
        compact(chat);
        Fill();
    }

    void ForgetSelected()
    {
        string chat = Selected();
        if (chat == null) return;
        Sessions.Remove(chat);
        Fill();
    }
}
