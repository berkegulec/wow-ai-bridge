using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

namespace WowAiBridge;

// Soruyla gelen ekran görüntüsü. Addon oyunun kendi Screenshot() komutunu çağırır,
// resim oyunun Screenshots klasörüne düşer; addon soruyla birlikte görüntünün alındığı
// anı (unix saniye) gönderir. Uygulama o ana en yakın resmi bulur, Claude'un rahat
// okuyacağı boyuta küçültüp sandbox'a yazar. Oyunun kendi dosyasına dokunmaz.
static class ScreenCapture
{
    const int MaxEdge = 1568; // Claude bundan büyük resmi zaten küçültür; küçük resim daha hızlı gider
    static readonly string[] Types = { ".jpg", ".jpeg", ".png", ".tga" };

    public static string Dir(string wow) => Path.Combine(wow, "Screenshots");

    public static async Task<string> Prepare(string wow, long shotAt, string id)
    {
        string dir = Dir(wow);
        var at = DateTimeOffset.FromUnixTimeSeconds(shotAt).UtcDateTime;
        FileInfo file = null;
        // Soru genelde görüntüden saniyeler sonra gelir; yine de oyunun dosyayı yazması beklenir.
        for (int i = 0; i < 20 && file == null; i++)
        {
            if (Directory.Exists(dir))
                file = new DirectoryInfo(dir).GetFiles()
                    .Where(f => Types.Contains(f.Extension.ToLowerInvariant())
                        && f.LastWriteTimeUtc >= at.AddSeconds(-3) && f.LastWriteTimeUtc <= at.AddMinutes(2))
                    .OrderBy(f => Math.Abs((f.LastWriteTimeUtc - at).TotalSeconds))
                    .FirstOrDefault();
            if (file == null) await Task.Delay(500);
        }
        // Bu metinler yalnız uygulamanın kaydına düşer (arayüz dili); oyuncuya Claude söyler.
        if (file == null)
            throw new FileNotFoundException(Locale.T("oyunun Screenshots klasöründe o ana ait resim yok", "no picture from that moment in the game's Screenshots folder"));
        if (file.Extension.Equals(".tga", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException(Locale.T("oyun görüntüyü TGA olarak kaydetti", "the game saved the screenshot as TGA"));

        byte[] bytes = await ReadWhenComplete(file.FullName);
        using var source = Image.FromStream(new MemoryStream(bytes));
        double scale = Math.Min(1.0, MaxEdge / (double)Math.Max(source.Width, source.Height));
        int w = Math.Max(1, (int)Math.Round(source.Width * scale)), h = Math.Max(1, (int)Math.Round(source.Height * scale));
        using var bmp = new Bitmap(w, h);
        using (var g = Graphics.FromImage(bmp))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.DrawImage(source, 0, 0, w, h);
        }
        Directory.CreateDirectory(Paths.SandboxDir);
        string safeId = string.Concat((id ?? "x").Where(char.IsLetterOrDigit));
        string output = Path.Combine(Paths.SandboxDir, $"screen-{safeId}.jpg");
        var codec = ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid);
        using var quality = new EncoderParameters(1);
        quality.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 88L);
        bmp.Save(output, codec, quality);
        return output;
    }

    // Oyun dosyayı hâlâ yazıyor olabilir: boyutu iki okumada aynı kalınca alınır.
    static async Task<byte[]> ReadWhenComplete(string path)
    {
        long last = -1;
        for (int i = 0; i < 20; i++)
        {
            try
            {
                long size = new FileInfo(path).Length;
                if (size > 0 && size == last)
                    return await File.ReadAllBytesAsync(path);
                last = size;
            }
            catch (IOException) { }
            await Task.Delay(250);
        }
        return await File.ReadAllBytesAsync(path);
    }
}
