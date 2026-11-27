// ClaudeChat sessiz "sesi": ses çıkarmayan bir SAPI 5 metin okuma motoru.
// Oyun bu sesle bir metni okutmak istediğinde metin hoparlöre değil, WoW AI
// Bridge uygulamasının klasörüne dosya olarak gider.
//
// Windows'la gelen C# derleyicisiyle derlenir (.NET Framework 4):
//   csc /target:library /out:ClaudeChatVoice.dll ClaudeChatVoice.cs
// ve bir COM sınıfı + SAPI ses kaydı olarak tanıtılır (uygulamadaki Installer.cs).
//
// Ses bütün sisteme görünür; her program bu sesle konuşturabilir. Bu yüzden:
//  - yalnız ClaudeChat mesajları ("CLCH:...") dosyaya yazılır; başka her metin
//    atılır ve kayda bile geçmez;
//  - veri klasörüne konmuş bir bağlantı (junction/symlink) üzerinden yazılmaz.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]

namespace ClaudeChat.Voice
{
    [ComImport, Guid("5B559F40-E952-11D2-BB91-00C04F8EE6C0"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface ISpObjectWithToken
    {
        [PreserveSig] int SetObjectToken(IntPtr pToken);
        [PreserveSig] int GetObjectToken(out IntPtr ppToken);
    }

    [ComImport, Guid("A74D7C8E-4CC5-4F2F-A6EB-804DEE18500E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface ISpTTSEngine
    {
        [PreserveSig] int Speak(uint dwSpeakFlags, ref Guid rguidFormatId, IntPtr pWaveFormatEx, IntPtr pTextFragList, IntPtr pOutputSite);
        [PreserveSig] int GetOutputFormat(IntPtr pTargetFmtId, IntPtr pTargetWaveFormatEx, out Guid pOutputFormatId, out IntPtr ppCoMemOutputWaveFormatEx);
    }

    [ComVisible(true), Guid("42C173FB-FA48-4AF3-8AE5-0F50145CC7A4"), ClassInterface(ClassInterfaceType.None)]
    public class Engine : ISpTTSEngine, ISpObjectWithToken
    {
        static readonly Guid WaveFormatEx = new Guid("C31ADBAE-527F-4ff5-A230-F62BB61FF70C");
        static int counter;
        IntPtr token = IntPtr.Zero;

        // "CLCH:<id>:<parça>/<parça sayısı>:<base64>" (oyunun "Start"/"End" yer imleri etrafında olabilir)
        static readonly Regex Request = new Regex(
            @"^\s*(?:Start)?\s*CLCH:[^:\s]{1,64}:\d{1,4}/\d{1,4}:[A-Za-z0-9+/=\s]*(?:End)?\s*$",
            RegexOptions.CultureInvariant);
        const int MaxText = 200000;

        static bool IsOurs(string text)
        {
            return text.Length <= MaxText && Request.IsMatch(text);
        }

        static string DataDir()
        {
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ClaudeChat");
        }

        static bool IsLink(string path)
        {
            try { return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0; }
            catch (FileNotFoundException) { return false; }
            catch (DirectoryNotFoundException) { return false; }
            catch { return true; }
        }

        static string SafeDir(string dir)
        {
            string data = DataDir();
            if (IsLink(data)) return null;
            if (dir != data && IsLink(dir)) return null;
            Directory.CreateDirectory(dir);
            if (IsLink(data) || IsLink(dir)) return null;
            return dir;
        }

        // Tanı kaydı: %APPDATA%\ClaudeChat\voice-engine.log (küçük tutulur). Okunan metin asla yazılmaz.
        static void Log(string msg)
        {
            try
            {
                string dir = SafeDir(DataDir());
                if (dir == null) return;
                string file = Path.Combine(dir, "voice-engine.log");
                if (IsLink(file)) return;
                if (File.Exists(file) && new FileInfo(file).Length > 200000) File.Delete(file);
                string proc = "?";
                try { proc = System.Diagnostics.Process.GetCurrentProcess().ProcessName; } catch { }
                File.AppendAllText(file, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + " [" + proc + "] " + msg + Environment.NewLine);
            }
            catch { }
        }

        public Engine()
        {
            Log("ses yüklendi (" + (IntPtr.Size * 8) + " bit)");
        }

        public int SetObjectToken(IntPtr pToken)
        {
            if (pToken != IntPtr.Zero) Marshal.AddRef(pToken);
            if (token != IntPtr.Zero) Marshal.Release(token);
            token = pToken;
            return 0;
        }

        public int GetObjectToken(out IntPtr ppToken)
        {
            ppToken = token;
            if (token != IntPtr.Zero) Marshal.AddRef(token);
            return 0;
        }

        // 16 kHz, 16 bit, mono PCM (zaten hiç ses yazılmaz).
        public int GetOutputFormat(IntPtr pTargetFmtId, IntPtr pTargetWaveFormatEx, out Guid pOutputFormatId, out IntPtr ppCoMemOutputWaveFormatEx)
        {
            pOutputFormatId = WaveFormatEx;
            IntPtr wfx = Marshal.AllocCoTaskMem(18);
            Marshal.WriteInt16(wfx, 0, 1);        // wFormatTag = PCM
            Marshal.WriteInt16(wfx, 2, 1);        // nChannels
            Marshal.WriteInt32(wfx, 4, 16000);    // nSamplesPerSec
            Marshal.WriteInt32(wfx, 8, 32000);    // nAvgBytesPerSec
            Marshal.WriteInt16(wfx, 12, 2);       // nBlockAlign
            Marshal.WriteInt16(wfx, 14, 16);      // wBitsPerSample
            Marshal.WriteInt16(wfx, 16, 0);       // cbSize
            ppCoMemOutputWaveFormatEx = wfx;
            return 0;
        }

        // SPVTEXTFRAG { SPVTEXTFRAG* pNext; SPVSTATE State; LPCWSTR pTextStart; ULONG ulTextLen; ... }
        // SPVSTATE, SPVACTIONS eAction ile başlar (pNext'in hemen ardından).
        static int TextOffset { get { return IntPtr.Size == 8 ? 80 : 56; } }
        static int ActionOffset { get { return IntPtr.Size; } }
        const int SPVA_Speak = 0, SPVA_SpellOut = 4;

        public int Speak(uint dwSpeakFlags, ref Guid rguidFormatId, IntPtr pWaveFormatEx, IntPtr pTextFragList, IntPtr pOutputSite)
        {
            try
            {
                StringBuilder sb = new StringBuilder();
                IntPtr frag = pTextFragList;
                int guard = 0;
                while (frag != IntPtr.Zero && guard++ < 100000)
                {
                    // Yalnız okunacak metin: oyunun gönderdiği yer imleri ("Start", "End") atlanır.
                    int action = Marshal.ReadInt32(frag, ActionOffset);
                    IntPtr text = Marshal.ReadIntPtr(frag, TextOffset);
                    int len = Marshal.ReadInt32(frag, TextOffset + IntPtr.Size);
                    if ((action == SPVA_Speak || action == SPVA_SpellOut) && text != IntPtr.Zero && len > 0)
                        sb.Append(Marshal.PtrToStringUni(text, len));
                    frag = Marshal.ReadIntPtr(frag, 0);
                }
                string all = sb.ToString();
                if (!IsOurs(all)) return 0; // başkasının metni: tutulmaz, kaydı bile yazılmaz
                Log("mesaj alındı: " + all.Length + " karakter");
                Deliver(all);
            }
            catch (Exception e)
            {
                Log("Speak hatası: " + e.Message); // oyunun konuşma akışını asla bozma
            }
            return 0;
        }

        static void Deliver(string text)
        {
            if (string.IsNullOrEmpty(text)) return;
            string dir = SafeDir(Path.Combine(DataDir(), "tts-inbox"));
            if (dir == null)
            {
                Log("gelen kutusu reddedildi (bağlantı)");
                return;
            }
            string name = DateTime.UtcNow.Ticks.ToString("D20") + "-" + Interlocked.Increment(ref counter).ToString("D6");
            string tmp = Path.Combine(dir, name + ".tmp");
            File.WriteAllText(tmp, text, new UTF8Encoding(false));
            File.Move(tmp, Path.Combine(dir, name + ".txt"));
        }
    }
}
