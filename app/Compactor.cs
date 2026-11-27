using System.Globalization;

namespace WowAiBridge;

// Hafızası açık sohbetin Claude oturumu her soruda büyür ve Claude her soruda bütün konuşmayı
// yeniden okur: soru yavaşlar, kullanım hakkı hızlı gider. Son sorudaki bağlam ayardaki sınırı
// (AppSettings.CompactAt) geçince oturum arka planda Claude Code'un /compact komutuyla özetlenir:
// oturum aynı kalır, eski konuşma kısa bir özete döner. Aynı sohbetin sıradaki sorusu özetin
// bitmesini bekler; soru sürerken de o sohbet özetlenmez (ikisi aynı oturum dosyasına yazar).
static class Compactor
{
    static readonly object gate = new();
    static readonly Dictionary<string, Task> running = new();
    static readonly Dictionary<string, int> asking = new();
    static readonly Dictionary<string, int> failedAt = new(); // başarısız özetin bağlamı
    const int RetryAfterGrowth = 20000; // başarısız özet, bağlam bu kadar büyümeden yeniden denenmez

    // Bir özet başladı ya da bitti, ya da oturumlu bir soru bitti (Oturumlar penceresi tazelenir).
    public static event Action Changed;

    public static bool IsRunning(string chat)
    {
        lock (gate) return running.ContainsKey(chat);
    }

    // Oturumlu sorudan önce: o sohbetin özeti sürüyorsa bitmesini bekler, sonra soruyu "sürüyor" sayar.
    public static async Task Enter(string chat, Action<string> log, CancellationToken cancel)
    {
        bool told = false;
        while (true)
        {
            Task t;
            lock (gate)
            {
                if (!running.TryGetValue(chat, out t))
                {
                    asking[chat] = asking.GetValueOrDefault(chat) + 1;
                    return;
                }
            }
            if (!told)
            {
                log(Locale.T("Bu sohbetin oturumu özetleniyor: soru, özet bitince sorulacak.",
                    "This chat's session is being summarized: the question goes out when it is done."));
                told = true;
            }
            await t.WaitAsync(cancel);
        }
    }

    public static void Leave(string chat)
    {
        lock (gate)
        {
            if (asking.TryGetValue(chat, out int n) && n > 1) asking[chat] = n - 1;
            else asking.Remove(chat);
        }
        Changed?.Invoke();
    }

    // Cevaptan sonra: bağlam sınırı geçtiyse özeti başlatır.
    public static void AfterAnswer(AppSettings cfg, string chat, Action<string> log)
    {
        var k = Sessions.Get(chat);
        if (k == null || cfg.CompactAt <= 0 || k.Tokens < cfg.CompactAt) return;
        lock (gate)
            if (failedAt.TryGetValue(chat, out int f) && k.Tokens < f + RetryAfterGrowth) return;
        Start(cfg, chat, log, auto: true);
    }

    // true: özet başladı ya da zaten sürüyordu.
    public static bool Start(AppSettings cfg, string chat, Action<string> log, bool auto)
    {
        var k = Sessions.Get(chat);
        if (k == null) return false;
        lock (gate)
        {
            if (running.ContainsKey(chat)) return true;
            if (asking.ContainsKey(chat))
            {
                log(Locale.T("Bu sohbete şu an soru soruluyor: cevap gelince yeniden dene.",
                    "A question is going on in this chat: try again when the answer is in."));
                return false;
            }
            // Task.Run: gövde başka iş parçacığında başlar, bitişteki running.Remove bu kilit bırakılınca çalışır.
            var copy = cfg.Copy();
            running[chat] = Task.Run(() => Run(copy, chat, k.Id, k.Name, k.Lang, k.Tokens, log, auto));
        }
        Changed?.Invoke();
        return true;
    }

    static async Task Run(AppSettings cfg, string chat, string id, string name, string lang, int tokens, Action<string> log, bool auto)
    {
        name = string.IsNullOrWhiteSpace(name) ? Locale.T("Sohbet", "Chat") : name;
        log(auto
            ? Locale.T($"\"{name}\" oturumunun bağlamı {Size(tokens)} token: arka planda özetleniyor.",
                $"\"{name}\" session context is {Size(tokens)} tokens: summarizing in the background.")
            : Locale.T($"\"{name}\" oturumu özetleniyor.", $"Summarizing the \"{name}\" session."));
        try
        {
            var c = await ClaudeClient.Compact(cfg, Prompts.System(Locale.Norm(lang)), id);
            Sessions.Compacted(chat, id, c.SessionId, c.Before > 0 ? c.Before : tokens, c.After);
            lock (gate) failedAt.Remove(chat);
            log(Locale.T($"\"{name}\" özetlendi ({c.Seconds:0} sn): {Size(c.Before)} → özet {Size(c.After)} token. Sohbet özetin üstünden devam eder.",
                $"\"{name}\" summarized ({c.Seconds:0} s): {Size(c.Before)} → a {Size(c.After)}-token summary. The chat goes on from the summary."));
        }
        catch (ClaudeClient.SessionMissingException)
        {
            log(Locale.T($"\"{name}\" özetlenemedi: Claude oturumu bulunamadı (sıradaki soru yeni oturum açar).",
                $"Could not summarize \"{name}\": the Claude session was not found (the next question opens a new one)."));
        }
        catch (Exception e)
        {
            lock (gate) failedAt[chat] = tokens;
            log(Locale.T($"\"{name}\" özetlenemedi: ", $"Could not summarize \"{name}\": ") + e.Message);
        }
        finally
        {
            lock (gate) running.Remove(chat);
            Changed?.Invoke();
        }
    }

    // 820 → "820", 1234 → "1,2 bin" / "1.2k", 82400 → "82 bin" / "82k".
    public static string Size(int n)
    {
        if (n < 1000) return n.ToString(CultureInfo.InvariantCulture);
        double k = n / 1000.0;
        var culture = Locale.En ? CultureInfo.InvariantCulture : CultureInfo.GetCultureInfo("tr-TR");
        string num = k < 10 ? k.ToString("0.#", culture) : k.ToString("0", culture);
        return Locale.En ? num + "k" : num + " bin";
    }
}
