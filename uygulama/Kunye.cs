namespace ClaudeWowKoprusu;

// Künye: uygulamanın başlığındaki "Sürüm · geliştiren · GitHub" satırı. Oyundaki
// karşılığı yardım penceresinin "Hakkında" bölümü (yazar ve adres ClaudeChat.toc'ta).
static class Kunye
{
    public const string Author = "berkegulec";
    public const string AuthorUrl = "https://github.com/berkegulec";
    public const string RepoUrl = "https://github.com/berkegulec/wow-ai-bridge";

    public static string Version =>
        typeof(Kunye).Assembly.GetName().Version?.ToString(3) ?? "?";
}
