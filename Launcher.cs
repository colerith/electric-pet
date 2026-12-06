using System;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

[assembly: AssemblyTitle("电波桌宠")]
[assembly: AssemblyProduct("电波桌宠")]
[assembly: AssemblyVersion("0.1.0.0")]
[assembly: AssemblyFileVersion("0.1.0.0")]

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
                using (var runspace = RunspaceFactory.CreateRunspace())
                using (var shell = PowerShell.Create())
                {
                    runspace.ApartmentState = ApartmentState.STA;
                    runspace.ThreadOptions = PSThreadOptions.UseCurrentThread;
                    runspace.Open();
                    shell.Runspace = runspace;
                    shell.AddScript(script.ReadToEnd())
                        .AddParameter("AiModule", ai.ReadToEnd())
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
