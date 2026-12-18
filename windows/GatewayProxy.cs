using System.Net.Http;
using System.Text;
using System.Text.RegularExpressions;

namespace HolixDialogue;

public sealed class GatewayProxy
{
    private static readonly Regex Token = new(@"^[A-Za-z0-9_-]{8,128}$", RegexOptions.Compiled);
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(30) };

    public async Task<(int Status, byte[] Body, string Type)> Exchange(
        SettingsStore settings,
        string method,
        string path,
        byte[]? body,
        string? contentType,
        string? apiKey)
    {
        var upstream = Map(path);
        if (upstream == null)
        {
            return (404, Encoding.UTF8.GetBytes("{\"detail\":\"unknown\"}"), "application/json");
        }
        var profile = Uri.EscapeDataString(settings.Profile);
        if (!Uri.TryCreate(settings.Gateway.TrimEnd('/') + upstream + "?profile=" + profile, UriKind.Absolute, out var target))
        {
            return (404, Encoding.UTF8.GetBytes("{\"detail\":\"unknown\"}"), "application/json");
        }
        using var request = new HttpRequestMessage(new HttpMethod(string.IsNullOrEmpty(method) ? "GET" : method), target);
        if (body is { Length: > 0 })
        {
            request.Content = new ByteArrayContent(body);
            request.Content.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue(
                string.IsNullOrWhiteSpace(contentType) ? "application/json" : contentType);
        }
        var key = string.IsNullOrWhiteSpace(apiKey) ? settings.ApiKey : apiKey.Trim();
        if (!string.IsNullOrEmpty(key)) request.Headers.TryAddWithoutValidation("X-API-Key", key);
        try
        {
            using var response = await _http.SendAsync(request);
            var bytes = await response.Content.ReadAsByteArrayAsync();
            var type = response.Content.Headers.ContentType?.ToString() ?? "application/octet-stream";
            return ((int)response.StatusCode, bytes, type);
        }
        catch (HttpRequestException)
        {
            return (502, Encoding.UTF8.GetBytes("{\"detail\":\"gateway\"}"), "application/json");
        }
        catch (TaskCanceledException)
        {
            return (502, Encoding.UTF8.GetBytes("{\"detail\":\"gateway\"}"), "application/json");
        }
    }

    private static string? Map(string path)
    {
        if (path == "/settings") return "/v1/voice/settings";
        if (path == "/print") return "/v1/voice/print";
        if (path == "/upload") return "/v1/voice/upload";
        if (path == "/messengers") return "/v1/voice/messengers";
        const string prefix = "/media/";
        if (!path.StartsWith(prefix, StringComparison.Ordinal)) return null;
        var token = path[prefix.Length..];
        return Token.IsMatch(token) ? "/v1/voice/media/" + token : null;
    }
}
