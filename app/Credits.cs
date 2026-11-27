namespace WowAiBridge;

// Künye: uygulamanın başlığındaki "Sürüm · geliştiren · GitHub" satırı. Oyundaki
// karşılığı yardım penceresinin "Hakkında" bölümü (yazar ve adres ClaudeChat.toc'ta).
static class Credits
{
    public const string Author = "berkegulec";
    public const string AuthorUrl = "https://github.com/berkegulec";
    public const string RepoUrl = "https://github.com/berkegulec/wow-ai-bridge";

    public static string Version =>
        typeof(Credits).Assembly.GetName().Version?.ToString(3) ?? "?";
}
