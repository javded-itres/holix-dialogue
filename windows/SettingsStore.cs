using System.IO;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace HolixDialogue;

public sealed class SettingsStore
{
    private static readonly Regex Scheme = new(@"^[a-z][a-z0-9+.-]*://", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    private static readonly Regex ProfileName = new(@"^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$", RegexOptions.Compiled);
    private readonly string _path;

    public string Gateway { get; set; } = "https://messengers.holix-agent.ru";
    public string Profile { get; set; } = "default";
    public string ApiKey { get; set; } = "";
    public bool CoreVisible { get; set; } = true;
    public double CoreX { get; set; } = double.NaN;
    public double CoreY { get; set; } = double.NaN;
    public string SaveFolder { get; set; } = "";

    public SettingsStore()
    {
        var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "HolixDialogue");
        Directory.CreateDirectory(dir);
        _path = Path.Combine(dir, "settings.json");
        Load();
        Gateway = LocalAgent.Gateway;
        Profile = LocalAgent.Profile;
        ApiKey = "";
    }

    public void Save()
    {
        Gateway = NormalizeGateway(Gateway);
        Profile = NormalizeProfile(Profile);
        var json = JsonSerializer.Serialize(new Persisted(Gateway, Profile, ApiKey, CoreVisible, CoreX, CoreY, SaveFolder));
        File.WriteAllText(_path, json);
    }

    private void Load()
    {
        if (!File.Exists(_path)) return;
        try
        {
            var stored = JsonSerializer.Deserialize<Persisted>(File.ReadAllText(_path));
            if (stored == null) return;
            Gateway = NormalizeGateway(stored.Gateway);
            Profile = NormalizeProfile(stored.Profile);
            ApiKey = stored.ApiKey ?? "";
            CoreVisible = stored.CoreVisible;
            CoreX = stored.CoreX;
            CoreY = stored.CoreY;
            SaveFolder = stored.SaveFolder ?? "";
        }
        catch (JsonException)
        {
            // A broken settings file falls back to the defaults.
        }
    }

    public static string NormalizeGateway(string? raw)
    {
        var address = (raw ?? "").Trim().TrimEnd('/');
        if (address.Length == 0 || IsRetiredDefault(address)) return "https://messengers.holix-agent.ru";
        if (!Scheme.IsMatch(address)) address = "http://" + address;
        return address;
    }

    private static bool IsRetiredDefault(string address)
    {
        var trimmed = address.Trim().TrimEnd('/');
        return trimmed is "http://localhost:8001"
            or "http://127.0.0.1:8001"
            or "http://127.0.0.1:8000"
            or "http://localhost:8000";
    }

    public static string NormalizeProfile(string? raw)
    {
        var name = (raw ?? "").Trim();
        if (name.Contains("..") || name.Contains('/') || name.Contains('\\')) return "default";
        return ProfileName.IsMatch(name) ? name : "default";
    }

    private sealed record Persisted(
        string Gateway,
        string Profile,
        string? ApiKey,
        bool CoreVisible,
        double CoreX,
        double CoreY,
        string? SaveFolder = null);
}
