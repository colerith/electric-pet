using System;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

[assembly: AssemblyTitle("电波桌宠")]
[assembly: AssemblyProduct("电波桌宠")]
[assembly: AssemblyVersion("0.2.0.0")]
[assembly: AssemblyFileVersion("0.2.0.0")]

public static class ElectricPetHost
{
    private static readonly HttpClient Http = new HttpClient(new HttpClientHandler
    {
        AllowAutoRedirect = false,
        AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
    }) { Timeout = TimeSpan.FromSeconds(90), MaxResponseContentBufferSize = 4 * 1024 * 1024 };

    public static Stream Asset(string name)
    {
        var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
        if (stream == null) throw new FileNotFoundException(name);
        return stream;
    }

    public static string Protect(string text)
    {
        if (String.IsNullOrEmpty(text)) return "";
        return Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(text), null, DataProtectionScope.CurrentUser));
    }

    public static string Unprotect(string encrypted)
    {
        if (String.IsNullOrEmpty(encrypted)) return "";
        return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(encrypted), null, DataProtectionScope.CurrentUser));
    }

    public static async Task<string> Post(string endpoint, string protocol, string key, string json, CancellationToken token)
    {
        using (var request = new HttpRequestMessage(HttpMethod.Post, endpoint))
        {
            request.Content = new StringContent(json, Encoding.UTF8, "application/json");
            if (protocol == "claude")
            {
                request.Headers.Add("anthropic-version", "2026-10-21");
                if (key.Length > 0) request.Headers.Add("x-api-key", key);
            }
            else if (protocol == "gemini")
            {
                if (key.Length > 0) request.Headers.Add("x-goog-api-key", key);
            }
            else if (key.Length > 0)
            {
                request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", key);
            }
            using (var response = await Http.SendAsync(request, token).ConfigureAwait(false))
            {
                if (!response.IsSuccessStatusCode)
                    throw new InvalidOperationException("HTTP " + (int)response.StatusCode);
                return await response.Content.ReadAsStringAsync().ConfigureAwait(false);
            }
        }
    }

    public static async Task<byte[]> Speak(string endpoint, bool fish, string model, string key, string json, CancellationToken token)
    {
        using (var request = new HttpRequestMessage(HttpMethod.Post, endpoint))
        {
            request.Content = new StringContent(json, Encoding.UTF8, "application/json");
            request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", key);
            if (fish) request.Headers.Add("model", model);
            using (var response = await Http.SendAsync(request, token).ConfigureAwait(false))
            {
                if (!response.IsSuccessStatusCode)
                    throw new InvalidOperationException("HTTP " + (int)response.StatusCode);
                return await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
            }
        }
    }

    public static byte[] DecodeHex(string hex)
    {
        if (hex.Length % 2 != 0) throw new FormatException("Invalid audio data");
        var bytes = new byte[hex.Length / 2];
        for (int index = 0; index < bytes.Length; index++)
        {
            int position = index * 2;
            int high = HexDigit(hex[position]);
            int low = HexDigit(hex[position + 1]);
            bytes[index] = (byte)((high << 4) | low);
        }
        return bytes;
    }

    private static int HexDigit(char value)
    {
        if (value >= '0' && value <= '9') return value - '0';
        if (value >= 'a' && value <= 'f') return value - 'a' + 10;
        if (value >= 'A' && value <= 'F') return value - 'A' + 10;
        throw new FormatException("Invalid audio data");
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct LastInput { public uint Size; public uint Tick; }

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] private static extern bool GetLastInputInfo(ref LastInput info);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr handle, out Rect rect);
    [DllImport("user32.dll")] private static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] private static extern IntPtr GetWindowLongPtr(IntPtr handle, int index);
    [DllImport("user32.dll")] private static extern IntPtr SetWindowLongPtr(IntPtr handle, int index, IntPtr value);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr handle, StringBuilder name, int size);

    public static double IdleSeconds()
    {
        var info = new LastInput { Size = (uint)Marshal.SizeOf(typeof(LastInput)) };
        if (!GetLastInputInfo(ref info)) return 0;
        return unchecked((uint)Environment.TickCount - info.Tick) / 1000.0;
    }

    public static bool ForegroundCoversMonitor()
    {
        IntPtr handle = GetForegroundWindow();
        Rect rect;
        if (handle == IntPtr.Zero || handle == GetShellWindow() || !GetWindowRect(handle, out rect)) return false;
        var name = new StringBuilder(64);
        GetClassName(handle, name, name.Capacity);
        if (name.ToString() == "WorkerW" || name.ToString() == "Progman") return false;
        var bounds = Screen.FromHandle(handle).Bounds;
        return rect.Left <= bounds.Left && rect.Top <= bounds.Top &&
            rect.Right >= bounds.Right && rect.Bottom >= bounds.Bottom;
    }

    public static void MakePassive(IntPtr handle)
    {
        const int exStyle = -20;
        const long transparentAndNoActivate = 0x08000020;
        long style = GetWindowLongPtr(handle, exStyle).ToInt64();
        SetWindowLongPtr(handle, exStyle, new IntPtr(style | transparentAndNoActivate));
    }

    [STAThread]
    private static int Main(string[] args)
    {
        bool test = args.Length == 1 && (args[0] == "--smoke-test" || args[0] == "--integration-test");
        using (var mutex = new Mutex(false, "Local\\ElectricPetDesktop"))
        {
            bool ownsMutex = false;
            try
            {
                if (!test)
                {
                    try { ownsMutex = mutex.WaitOne(0); }
                    catch (AbandonedMutexException) { ownsMutex = true; }
                    if (!ownsMutex) return 0;
                }
                ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
                using (var script = new StreamReader(Asset("ElectricPet.ps1"), Encoding.UTF8))
                using (var ai = new StreamReader(Asset("Ai.ps1"), Encoding.UTF8))
                using (var desktop = new StreamReader(Asset("DesktopUi.ps1"), Encoding.UTF8))
                using (var companion = new StreamReader(Asset("Companionship.ps1"), Encoding.UTF8))
                using (var voice = new StreamReader(Asset("Voice.ps1"), Encoding.UTF8))
                using (var runspace = RunspaceFactory.CreateRunspace())
                using (var shell = PowerShell.Create())
                {
                    runspace.ApartmentState = ApartmentState.STA;
                    runspace.ThreadOptions = PSThreadOptions.UseCurrentThread;
                    runspace.Open();
                    shell.Runspace = runspace;
                    shell.AddScript(script.ReadToEnd())
                        .AddParameter("AiModule", ai.ReadToEnd())
                        .AddParameter("DesktopModule", desktop.ReadToEnd())
                        .AddParameter("CompanionModule", companion.ReadToEnd())
                        .AddParameter("VoiceModule", voice.ReadToEnd())
                        .AddParameter("SmokeTest", test)
                        .AddParameter("IntegrationTest", test && args[0] == "--integration-test");
                    shell.Invoke();
                    if (shell.Streams.Error.Count > 0)
                        throw new InvalidOperationException(shell.Streams.Error[0].ToString());
                }
                return 0;
            }
            catch (Exception error)
            {
                if (test)
                    File.WriteAllText(Path.Combine(Path.GetTempPath(), "ElectricPet-test-error.txt"), error.ToString());
                else
                    MessageBox.Show(error.Message, "电波桌宠", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
            finally
            {
                if (ownsMutex) mutex.ReleaseMutex();
            }
        }
    }
}
