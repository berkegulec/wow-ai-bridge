using System.Globalization;

namespace WowAiBridge;

// İki dil: Türkçe ve İngilizce. Uygulamanın kendi yazıları (pencereler, tepsi, kayıt)
// arayüz diline (Locale.En) göre seçilir; oyuna giden yazılar (hata cevapları gibi) o
// isteğin diline (Bridge.Request.Lang) göre. Metinler çağrıldığı yerde yan yana durur:
// Locale.T("Kaydet", "Save").
static class Locale
{
    static bool? en;

    // Arayüz İngilizce mi? Açılışta bir kez belirlenir; değişmesi yeniden başlatma ister.
    public static bool En => en ??= Resolve(AppSettings.Load().Language);

    // Arayüz dilinin kodu: "tr" ya da "en" (uygulamadan sorulan deneme sorusu bunu kullanır).
    public static string Code => En ? "en" : "tr";

    // Ayardaki değer: "tr", "en" ya da "auto" (Windows Türkçeyse Türkçe, değilse İngilizce).
    public static bool Resolve(string setting) => setting?.Trim().ToLowerInvariant() switch
    {
        "tr" => false,
        "en" => true,
        _ => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName != "tr",
    };

    // Bu çalıştırma için dili ayarlar (açılış ya da --lang); ayar dosyasına yazmaz.
    public static void Use(string setting) => en = Resolve(setting);

    // Arayüz dilindeki metin.
    public static string T(string tr, string en) => En ? en : tr;

    // Belirli bir isteğin dilindeki metin. Boş ya da bilinmeyen dil Türkçe sayılır:
    // eski addon sürümleri dil göndermez.
    public static string T(string lang, string tr, string en) => IsEn(lang) ? en : tr;

    public static bool IsEn(string lang) => string.Equals(lang?.Trim(), "en", StringComparison.OrdinalIgnoreCase);

    // İstek dilini "tr" ya da "en" yapar.
    public static string Norm(string lang) => IsEn(lang) ? "en" : "tr";
}
