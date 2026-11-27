using System.Globalization;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.Unicode;

namespace WowAiBridge;

// Soru geçmişi dosyası: %APPDATA%\ClaudeChat\gecmis.jsonl, her cevaplanan soru bir satır.
static class History
{
    public class Entry
    {
        [JsonPropertyName("at")] public DateTimeOffset At { get; set; }
        [JsonPropertyName("q")] public string Question { get; set; }
        [JsonPropertyName("a")] public string Answer { get; set; }
        [JsonPropertyName("ok")] public bool Ok { get; set; }
        [JsonPropertyName("model")] public string Model { get; set; }
        [JsonPropertyName("sec")] public double Seconds { get; set; }
        [JsonPropertyName("src")] public string Source { get; set; }
    }

    const long MaxBytes = 5 * 1024 * 1024;
    public const int MaxShown = 2000;
    static readonly object gate = new();
    // Türkçe harfler dosyada okunur kalsın.
    static readonly JsonSerializerOptions Json = new() { Encoder = JavaScriptEncoder.Create(UnicodeRanges.All) };

    public static void Append(Bridge.Activity a)
    {
        var at = a.At.AddTicks(-(a.At.Ticks % TimeSpan.TicksPerSecond));
        var entry = new Entry
        {
            At = new DateTimeOffset(at), Question = a.Question ?? "", Answer = a.Answer ?? "",
            Ok = a.Ok, Model = a.Model, Seconds = Math.Round(a.Seconds, 1), Source = a.Source,
        };
        string line = JsonSerializer.Serialize(entry, Json) + "\n";
        lock (gate)
        {
            Directory.CreateDirectory(Paths.DataDir);
            File.AppendAllText(Paths.HistoryFile, line, new UTF8Encoding(false));
            if (new FileInfo(Paths.HistoryFile).Length > MaxBytes) KeepNewestHalf();
        }
    }

    // Dosya 5 MB'ı geçince yalnız en yeni yarısı kalır.
    static void KeepNewestHalf()
    {
        string[] lines = File.ReadAllLines(Paths.HistoryFile, Encoding.UTF8);
        long kept = 0;
        int from = lines.Length;
        while (from > 0)
        {
            long size = Encoding.UTF8.GetByteCount(lines[from - 1]) + 1;
            if (kept + size > MaxBytes / 2) break;
            kept += size;
            from--;
        }
        var sb = new StringBuilder();
        for (int i = from; i < lines.Length; i++)
            if (lines[i].Length > 0) sb.Append(lines[i]).Append('\n');
        FileUtil.WriteAtomic(Paths.HistoryFile, sb.ToString());
    }

    // En yeniden eskiye, en çok MaxShown kayıt. Bozuk satırlar atlanır.
    public static List<Entry> Load()
    {
        string text;
        lock (gate)
        {
            if (!File.Exists(Paths.HistoryFile)) return new();
            using var fs = new FileStream(Paths.HistoryFile, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(fs, Encoding.UTF8);
            text = reader.ReadToEnd();
        }
        string[] lines = text.Split('\n');
        var list = new List<Entry>();
        for (int i = lines.Length - 1; i >= 0 && list.Count < MaxShown; i--)
        {
            if (string.IsNullOrWhiteSpace(lines[i])) continue;
            try
            {
                var k = JsonSerializer.Deserialize<Entry>(lines[i]);
                if (k != null) list.Add(k);
            }
            catch { /* yarım ya da bozuk satır */ }
        }
        return list;
    }
}

// Geçmiş soruları arayıp okumak için pencere.
class HistoryWindow : Form
{
    static readonly Color Bad = Color.FromArgb(205, 60, 60);
    static readonly Color Muted = Color.FromArgb(120, 120, 120);
    // Arama ve tarih arayüz diline göre: Türkçe kültürde "I" ile "i" eşleşmez, İngilizce aramada sorun olur.
    static CultureInfo Culture => Locale.En ? CultureInfo.InvariantCulture : CultureInfo.GetCultureInfo("tr-TR");
    static string DateFormat => Locale.En ? "yyyy-MM-dd HH:mm" : "dd.MM.yyyy HH:mm";

    readonly TextBox searchBox, detailBox;
    readonly ListView list;
    readonly Label countLabel;
    readonly Button copyButton;
    readonly SplitContainer split;
    readonly System.Windows.Forms.Timer searchTimer;
    List<History.Entry> all = new();

    public HistoryWindow(Icon icon)
    {
        Text = Locale.T("Soru geçmişi", "Question history");
        Icon = icon;
        Font = new Font("Segoe UI", 9.5f);
        AutoScaleMode = AutoScaleMode.Dpi;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(820, 640);
        MinimumSize = new Size(560, 420);

        var root = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, Padding = new Padding(14, 10, 14, 12) };
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        Controls.Add(root);

        // Arama
        var top = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, AutoSize = true, Margin = new Padding(0, 0, 0, 6) };
        top.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        top.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        searchBox = new TextBox
        {
            Dock = DockStyle.Fill, Margin = new Padding(0, 2, 10, 2),
            PlaceholderText = Locale.T("Ara: soruda ya da cevapta geçen bir kelime (ör. Hogger)", "Search: a word in the question or the answer (e.g. Hogger)"),
        };
        countLabel = new Label { AutoSize = true, ForeColor = Muted, Anchor = AnchorStyles.Right, Margin = new Padding(0, 5, 0, 0) };
        top.Controls.Add(searchBox, 0, 0);
        top.Controls.Add(countLabel, 1, 0);
        root.Controls.Add(top);

        // Liste (üstte) ve seçilenin tamamı (altta)
        split = new SplitContainer { Dock = DockStyle.Fill, Orientation = Orientation.Horizontal, SplitterWidth = 6, Margin = new Padding(0) };
        list = new ListView
        {
            Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true, MultiSelect = false, HideSelection = false,
            HeaderStyle = ColumnHeaderStyle.Nonclickable, ShowItemToolTips = true,
        };
        list.Columns.Add(Locale.T("Tarih", "Date"), 130);
        list.Columns.Add(Locale.T("Soru", "Question"), 450);
        list.Columns.Add("Model", 150);
        list.Resize += (_, _) => FitColumns();
        list.SelectedIndexChanged += (_, _) => ShowDetail(list.SelectedItems.Count > 0 ? (History.Entry)list.SelectedItems[0].Tag : null);
        detailBox = new TextBox
        {
            Dock = DockStyle.Fill, Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, WordWrap = true,
            BackColor = Color.FromArgb(250, 248, 246),
        };
        split.Panel1.Controls.Add(list);
        split.Panel2.Controls.Add(detailBox);
        root.Controls.Add(split);

        // Düğmeler
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft, AutoSize = true, WrapContents = false, Margin = new Padding(0, 8, 0, 0) };
        var close = new Button { Text = Locale.T("Kapat", "Close"), AutoSize = true, Margin = new Padding(6, 0, 0, 0) };
        close.Click += (_, _) => Close();
        copyButton = new Button { Text = Locale.T("Kopyala", "Copy"), AutoSize = true, Enabled = false, Margin = new Padding(6, 0, 0, 0) };
        copyButton.Click += (_, _) => CopyAnswer();
        buttons.Controls.AddRange(new Control[] { close, copyButton });
        root.Controls.Add(buttons);
        CancelButton = close;

        searchTimer = new System.Windows.Forms.Timer { Interval = 250 };
        searchTimer.Tick += (_, _) => { searchTimer.Stop(); Fill(); };
        searchBox.TextChanged += (_, _) => { searchTimer.Stop(); searchTimer.Start(); };

        Reload();
    }

    protected override void OnLoad(EventArgs e)
    {
        base.OnLoad(e);
        try { split.SplitterDistance = split.Height * 55 / 100; } catch { /* pencere çok küçük */ }
        FitColumns();
        searchBox.Focus();
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        searchTimer.Dispose();
        base.OnFormClosed(e);
    }

    // Dosyadan yeniden okur (pencere açıkken yeni cevaplar geldiyse).
    public void Reload()
    {
        try
        {
            SetEntries(History.Load());
        }
        catch (Exception e)
        {
            SetEntries(new List<History.Entry>());
            detailBox.Text = Locale.T("Geçmiş okunamadı: ", "Could not read the history: ") + e.Message;
        }
    }

    void SetEntries(List<History.Entry> entries)
    {
        all = entries;
        Fill();
    }

    void Fill()
    {
        string q = searchBox.Text.Trim();
        var shown = q == "" ? all : all.Where(k => Has(k.Question, q) || Has(Plain(k.Answer), q)).ToList();
        list.BeginUpdate();
        list.Items.Clear();
        foreach (var k in shown)
        {
            var item = new ListViewItem(k.At.LocalDateTime.ToString(DateFormat, Culture)) { Tag = k, ToolTipText = OneLine(k.Question, 400) };
            item.SubItems.Add(OneLine(k.Question, 200));
            item.SubItems.Add(k.Ok ? k.Model ?? "" : Locale.T("hata", "error"));
            if (!k.Ok) item.ForeColor = Bad;
            list.Items.Add(item);
        }
        list.EndUpdate();
        countLabel.Text = all.Count == 0 ? Locale.T("henüz kayıt yok", "no entries yet")
            : q == "" ? Locale.T($"{all.Count} kayıt", $"{all.Count} entries")
            : Locale.T($"{shown.Count} / {all.Count} kayıt", $"{shown.Count} / {all.Count} entries");
        if (list.Items.Count > 0) list.Items[0].Selected = true;
        else ShowDetail(null);
    }

    void FitColumns()
    {
        if (list.Columns.Count < 3) return;
        int rest = list.ClientSize.Width - list.Columns[0].Width - list.Columns[2].Width - 4;
        list.Columns[1].Width = Math.Max(120, rest);
    }

    void ShowDetail(History.Entry k)
    {
        copyButton.Enabled = k != null && !string.IsNullOrEmpty(k.Answer);
        if (k == null)
        {
            detailBox.Text = "";
            return;
        }
        string head = $"{k.At.LocalDateTime.ToString(DateFormat + ":ss", Culture)} · {(k.Ok ? k.Model ?? "Claude" : Locale.T("hata", "error"))} · {k.Seconds.ToString("0", Culture)} {Locale.T("sn", "s")} · {SourceLabel(k.Source)}";
        detailBox.Text = Crlf($"{head}\n\n{Locale.T("Soru", "Question")}:\n{k.Question}\n\n{Locale.T("Cevap", "Answer")}:\n{Plain(k.Answer)}");
    }

    void CopyAnswer()
    {
        if (list.SelectedItems.Count == 0) return;
        string answer = Crlf(Plain(((History.Entry)list.SelectedItems[0].Tag).Answer));
        if (answer == "") return;
        try { Clipboard.SetText(answer); }
        catch (Exception e) { MessageBox.Show(this, Locale.T("Panoya kopyalanamadı: ", "Could not copy to the clipboard: ") + e.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Warning); }
    }

    static bool Has(string text, string query) =>
        Culture.CompareInfo.IndexOf(text ?? "", query, CompareOptions.IgnoreCase) >= 0;

    // Cevaplar oyun biçiminde saklanır: "||" oyunda tek "|" görünür.
    static string Plain(string text) => (text ?? "").Replace("||", "|");

    static string Crlf(string text) => text.Replace("\r\n", "\n").Replace("\n", "\r\n");

    static string OneLine(string text, int max)
    {
        string t = System.Text.RegularExpressions.Regex.Replace(text ?? "", @"\s+", " ").Trim();
        return t.Length > max ? t[..max] + "…" : t;
    }

    static string SourceLabel(string source) => source switch
    {
        "pano" => Locale.T("pano", "clipboard"),
        "ses" => Locale.T("görünmez ses", "silent voice"),
        null or "" => Locale.T("bilinmiyor", "unknown"),
        _ => source,
    };
}
