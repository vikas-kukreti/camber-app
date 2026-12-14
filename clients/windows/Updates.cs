using System;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace Planner;

// Only the installed copy can schedule a silent, per-user upgrade.
static class Updates
{
    const string Releases = "https://github.com/vikas-kukreti/camber-app/releases";
    const string PublicKey = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEAa3v3qsS8Bk9asqKG4NGG9wjSaezfEn5L/+ISfvigCBlq8lm2Vbl4CVCsiIYV9U4/hufs8OUke5dv1m19Kr9ow==";
    static readonly string Local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    static readonly string Cache = Path.Combine(Local, "app.focuscore.planner", "Updates");
    static readonly string Setup = Path.Combine(Cache, "setup.exe");
    static readonly HttpClient Http = new() { Timeout = TimeSpan.FromMinutes(5), MaxResponseContentBufferSize = 16384 };
    static readonly object Gate = new();
    static Task<string>? checking;
    static byte[]? ready;

    public static bool Installed => string.Equals(Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory),
        Path.Combine(Local, "Programs", Brand.Name), StringComparison.OrdinalIgnoreCase);

    public static async Task Schedule(Action<string> notify)
    {
        if (!Installed) return;
        while (true)
        {
            var result = await Check();
            if (result != null && ready != null) notify(result);
            await Task.Delay(TimeSpan.FromDays(1));
        }
    }

    public static Task<string> Check()
    {
        // A Settings check can join the automatic launch check.
        lock (Gate)
        {
            if (checking is not { IsCompleted: false }) checking = CheckOnce();
            return checking;
        }
    }

    static async Task<string> CheckOnce()
    {
        try
        {
            return await Task.Run(Download);
        }
        catch (Exception e)
        {
            Debug.WriteLine(e);
            return "Couldn’t check for updates. Try again later.";
        }
    }

    static async Task<string> Download()
    {
        const string message = "Update ready. Quit from the tray to install it.";
        if (ready != null) return message;
        Directory.CreateDirectory(Cache);
        var envelope = await Http.GetFromJsonAsync<JsonElement>(Releases + "/latest/download/updates.json");
        var payload = envelope.GetProperty("payload").GetBytesFromBase64();
        using var key = ECDsa.Create();
        key.ImportSubjectPublicKeyInfo(Convert.FromBase64String(PublicKey), out _);
        if (!key.VerifyData(payload, envelope.GetProperty("signature").GetBytesFromBase64(),
            HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence))
            throw new InvalidDataException();
        var update = JsonSerializer.Deserialize<JsonElement>(payload);
        var version = Version.Parse(update.GetProperty("version").GetString()!);
        if (version <= typeof(Updates).Assembly.GetName().Version!)
        {
            File.Delete(Setup);
            return $"{Brand.Name} is up to date.";
        }
        var hash = Convert.FromHexString(update.GetProperty("windows").GetString()!);
        if (!File.Exists(Setup) || !Matches(Setup, hash))
        {
            var url = $"{Releases}/download/v{version}/{Brand.Name}-windows-x64.exe";
            using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(10));
            using var response = await Http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, timeout.Token);
            response.EnsureSuccessStatusCode();
            var size = update.GetProperty("windowsBytes").GetInt64();
            if (size is <= 0 or > 256_000_000 || response.Content.Headers.ContentLength != size)
                throw new InvalidDataException();
            await using (var file = File.Create(Setup + ".part"))
                await response.Content.CopyToAsync(file, timeout.Token);
            if (!Matches(Setup + ".part", hash)) throw new InvalidDataException();
            File.Move(Setup + ".part", Setup, true);
        }
        Volatile.Write(ref ready, hash);
        return message;
    }

    static bool Matches(string path, byte[] expected)
    {
        using var file = File.OpenRead(path);
        return SHA256.HashData(file).AsSpan().SequenceEqual(expected);
    }

    public static void InstallOnExit()
    {
        if (!Installed || Volatile.Read(ref ready) is not { } expected) return;
        try
        {
            using var file = File.OpenRead(Setup);
            if (SHA256.HashData(file).AsSpan().SequenceEqual(expected))
                Process.Start(new ProcessStartInfo(Setup, "/VERYSILENT /NORESTART /SUPPRESSMSGBOXES /SP-")
                    { UseShellExecute = false, WorkingDirectory = Cache });
        }
        catch (Exception e) { Debug.WriteLine(e); }
    }
}
