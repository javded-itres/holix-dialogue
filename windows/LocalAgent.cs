using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace HolixDialogue;

/// <summary>Starts a private Holix gateway. No account service and no API key.</summary>
public static class LocalAgent
{
    public const int Port = 8765;
    public const string Profile = "dialogue";
    private static Process? _process;

    public static string Gateway => "http://127.0.0.1:" + Port;

    public sealed class Config
    {
        public string Hub { get; set; } = "https://hub.mikrollm.ru/v1";
        public string SpeechHub { get; set; } = "https://hub.mikrollm.ru/v1";
        public string HubKey { get; set; } = "";
        public string Provider { get; set; } = "mikrollm";
        public string KeyEnv { get; set; } = "MIKROLLM_API_KEY";
        public string Preset { get; set; } = "mikrollm";
        public string Model { get; set; } = "";
        public string TtsModel { get; set; } = "silero-ru";
        public string TtsVoice { get; set; } = "xenia";
        public string SttModel { get; set; } = "whisper";
        public string Mcp { get; set; } = "";
    }

    public static string Home { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "HolixDialogue",
        "agent");

    public static Config Load()
    {
        var path = Path.Combine(Home, "settings.txt");
        var config = new Config();
        if (!File.Exists(path)) return config;
        foreach (var line in File.ReadAllLines(path))
        {
            var cut = line.IndexOf('=');
            if (cut <= 0) continue;
            var key = line[..cut];
            var value = line[(cut + 1)..].Replace("\\n", "\n");
            switch (key)
            {
                case "hub": if (value.Length > 0) config.Hub = value; break;
                case "speechHub": if (value.Length > 0) config.SpeechHub = value; break;
                case "hubKey": config.HubKey = value; break;
                case "provider": if (value.Length > 0) config.Provider = value; break;
                case "keyEnv": config.KeyEnv = value; break;
                case "preset": if (value.Length > 0) config.Preset = value; break;
                case "model": config.Model = value; break;
                case "ttsModel": if (value.Length > 0) config.TtsModel = value; break;
                case "ttsVoice": if (value.Length > 0) config.TtsVoice = value; break;
                case "sttModel": if (value.Length > 0) config.SttModel = value; break;
                case "mcp": config.Mcp = value; break;
            }
        }
        return config;
    }

    public static void Save(Config config)
    {
        Directory.CreateDirectory(Home);
        var body = string.Join("\n", new[]
        {
            "hub=" + config.Hub,
            "speechHub=" + config.SpeechHub,
            "hubKey=" + config.HubKey,
            "provider=" + config.Provider,
            "keyEnv=" + config.KeyEnv,
            "preset=" + config.Preset,
            "model=" + config.Model,
            "ttsModel=" + config.TtsModel,
            "ttsVoice=" + config.TtsVoice,
            "sttModel=" + config.SttModel,
            "mcp=" + config.Mcp.Replace("\n", "\\n"),
        });
        File.WriteAllText(Path.Combine(Home, "settings.txt"), body);
    }

    public static string Prepare(Config? config = null)
    {
        config ??= Load();
        Save(config);
        Directory.CreateDirectory(Home);
        WriteProfile(config);
        var binary = HolixBinary();
        if (binary == null) return "Агент не найден. Положите holix.exe рядом с приложением или задайте HOLIX_BIN.";
        BootstrapOnce(binary, config);
        try { if (_process is { HasExited: false }) _process.Kill(entireProcessTree: true); } catch (Exception) { }
        var start = new ProcessStartInfo(binary)
        {
            WorkingDirectory = Home,
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        start.ArgumentList.Add("-p");
        start.ArgumentList.Add(Profile);
        start.ArgumentList.Add("gateway");
        start.ArgumentList.Add("start");
        start.ArgumentList.Add("-f");
        start.ArgumentList.Add("--host");
        start.ArgumentList.Add("127.0.0.1");
        start.ArgumentList.Add("--port");
        start.ArgumentList.Add(Port.ToString());
        foreach (var pair in EnvironmentFor(config)) start.Environment[pair.Key] = pair.Value;
        try
        {
            _process = Process.Start(start);
            return "";
        }
        catch (Exception)
        {
            return "Не удалось запустить агент.";
        }
    }

    private static Dictionary<string, string> EnvironmentFor(Config config)
    {
        var hub = config.Hub.Trim();
        var speech = string.IsNullOrWhiteSpace(config.SpeechHub) ? hub : config.SpeechHub.Trim();
        var env = new Dictionary<string, string>
        {
            ["HOLIX_HOME"] = Home,
            ["HOLIX_ENV"] = "development",
            ["HOLIX_REQUIRE_AUTH"] = "false",
            ["REQUIRE_AUTH"] = "false",
            ["HOLIX_ALLOW_PARALLEL_GATEWAY"] = "1",
            ["HOLIX_GATEWAY_HOST"] = "127.0.0.1",
            ["HOLIX_GATEWAY_PORT"] = Port.ToString(),
            ["MIKROLLM_API_BASE"] = hub,
            ["MIKROLLM_API_KEY"] = config.KeyEnv == "MIKROLLM_API_KEY" || string.IsNullOrWhiteSpace(config.KeyEnv)
                ? (string.IsNullOrWhiteSpace(config.HubKey) ? InheritedHubKey() : config.HubKey)
                : InheritedHubKey(),
            ["HOLIX_TTS_BASE_URL"] = speech,
            ["HOLIX_TTS_API_KEY"] = config.KeyEnv == "MIKROLLM_API_KEY" || string.IsNullOrWhiteSpace(config.KeyEnv)
                ? (string.IsNullOrWhiteSpace(config.HubKey) ? InheritedHubKey() : config.HubKey)
                : InheritedHubKey(),
            ["HOLIX_TTS_MODEL"] = config.TtsModel,
            ["HOLIX_TTS_VOICE"] = config.TtsVoice,
            ["HOLIX_TTS_SAMPLE_RATE"] = "24000",
            ["HOLIX_WHISPER_BASE_URL"] = speech,
            ["HOLIX_WHISPER_API_KEY"] = config.KeyEnv == "MIKROLLM_API_KEY" || string.IsNullOrWhiteSpace(config.KeyEnv)
                ? (string.IsNullOrWhiteSpace(config.HubKey) ? InheritedHubKey() : config.HubKey)
                : InheritedHubKey(),
            ["HOLIX_WHISPER_MODEL"] = config.SttModel,
            ["HOLIX_WHISPER_BACKEND"] = "api",
        };
        var keyName = string.IsNullOrWhiteSpace(config.KeyEnv) ? "MIKROLLM_API_KEY" : config.KeyEnv.Trim();
        if (keyName != "MIKROLLM_API_KEY")
            env[keyName] = config.HubKey ?? "";
        return env;
    }

    private static void WriteProfile(Config config)
    {
        var dir = Path.Combine(Home, "profiles", Profile);
        Directory.CreateDirectory(dir);
        var provider = string.IsNullOrWhiteSpace(config.Provider) ? "mikrollm" : config.Provider.Trim();
        var keyName = (config.KeyEnv ?? "").Trim();
        var yaml = new StringBuilder();
        yaml.Append("default_provider: ").Append(Plain(provider)).Append("\nproviders:\n  ").Append(Plain(provider)).Append(":\n    base_url: ");
        yaml.Append(Quote(config.Hub));
        yaml.Append(keyName.Length == 0 ? "\n    api_key: \"\"\n" : "\n    api_key: ${" + keyName + "}\n");
        if (!string.IsNullOrWhiteSpace(config.Model))
        {
            yaml.Append("    default_model: ");
            yaml.Append(Quote(config.Model.Trim()));
            yaml.Append('\n');
        }
        var servers = McpYaml(config.Mcp);
        yaml.Append(servers.Length == 0 ? "mcp_servers: {}\n" : "mcp_servers:\n" + servers);
        File.WriteAllText(Path.Combine(dir, "config.yaml"), yaml.ToString());
    }

    private static string McpYaml(string text)
    {
        var yaml = new StringBuilder();
        foreach (var server in McpServers(text))
        {
            var name = Text(server, "name").TrimEnd(':');
            if (name.Length == 0) continue;
            var transport = Text(server, "transport");
            var kind = transport == "http" || transport == "sse" ? transport : "stdio";
            if (kind == "stdio")
            {
                var command = Text(server, "command");
                if (command.Length == 0) continue;
                yaml.Append("  ").Append(Plain(name)).Append(":\n    transport: stdio\n    command: ").Append(Quote(command)).Append('\n');
                if (server.TryGetProperty("args", out var args) && args.ValueKind == JsonValueKind.Array)
                {
                    var lines = new StringBuilder();
                    foreach (var arg in args.EnumerateArray())
                    {
                        var value = arg.GetString() ?? "";
                        if (value.Trim().Length == 0) continue;
                        lines.Append("      - ").Append(Quote(value)).Append('\n');
                    }
                    if (lines.Length > 0) yaml.Append("    args:\n").Append(lines);
                }
            }
            else
            {
                var url = Text(server, "url");
                if (url.Length == 0) continue;
                yaml.Append("  ").Append(Plain(name)).Append(":\n    transport: ").Append(kind).Append("\n    url: ").Append(Quote(url)).Append('\n');
            }
            var envLines = EnvYaml(server);
            if (envLines.Length > 0) yaml.Append("    env:\n").Append(envLines);
        }
        return yaml.ToString();
    }

    private static IEnumerable<JsonElement> McpServers(string text)
    {
        var trimmed = (text ?? "").Trim();
        if (trimmed.StartsWith("["))
        {
            JsonDocument? document = null;
            try { document = JsonDocument.Parse(trimmed); }
            catch (JsonException) { document = null; }
            if (document != null && document.RootElement.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in document.RootElement.EnumerateArray())
                {
                    if (item.ValueKind == JsonValueKind.Object) yield return item;
                }
                yield break;
            }
        }
        foreach (var raw in trimmed.Split('\n'))
        {
            var parts = raw.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length < 2) continue;
            var args = string.Join(",", parts.Skip(2).Select(part => JsonSerializer.Serialize(part)));
            var json = "{\"name\":" + JsonSerializer.Serialize(parts[0].TrimEnd(':'))
                + ",\"transport\":\"stdio\",\"command\":" + JsonSerializer.Serialize(parts[1])
                + ",\"args\":[" + args + "]}";
            using var document = JsonDocument.Parse(json);
            yield return document.RootElement.Clone();
        }
    }

    private static string EnvYaml(JsonElement server)
    {
        if (!server.TryGetProperty("env", out var env)) return "";
        var lines = new StringBuilder();
        if (env.ValueKind == JsonValueKind.Object)
        {
            foreach (var item in env.EnumerateObject().OrderBy(item => item.Name, StringComparer.Ordinal))
            {
                if (item.Name.Trim().Length == 0) continue;
                lines.Append("      ").Append(Plain(item.Name)).Append(": ").Append(Quote(item.Value.ToString())).Append('\n');
            }
        }
        else if (env.ValueKind == JsonValueKind.String)
        {
            foreach (var raw in (env.GetString() ?? "").Split('\n'))
            {
                var mark = raw.IndexOf('=');
                if (mark <= 0) continue;
                var key = raw[..mark].Trim();
                if (key.Length == 0) continue;
                lines.Append("      ").Append(Plain(key)).Append(": ").Append(Quote(raw[(mark + 1)..])).Append('\n');
            }
        }
        return lines.ToString();
    }

    private static string Text(JsonElement server, string name)
    {
        if (!server.TryGetProperty(name, out var value) || value.ValueKind != JsonValueKind.String) return "";
        return (value.GetString() ?? "").Trim();
    }

    private static string Plain(string value)
    {
        foreach (var ch in value)
        {
            if (!char.IsLetterOrDigit(ch) && ch != '-' && ch != '_') return Quote(value);
        }
        return value;
    }

    private static string Quote(string value) => "\"" + value.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";

    public static string Communal(string baseUrl, string path, string email, string code)
    {
        var root = (baseUrl ?? "").Trim().TrimEnd('/');
        if (root.Length == 0 || string.IsNullOrWhiteSpace(path)) return "{\"ok\":false,\"error\":\"Неверный адрес шлюза\"}";
        try
        {
            using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
            var body = JsonSerializer.Serialize(new { email, code });
            using var response = client.PostAsync(root + path, new StringContent(body, Encoding.UTF8, "application/json")).GetAwaiter().GetResult();
            var text = response.Content.ReadAsStringAsync().GetAwaiter().GetResult();
            if (string.IsNullOrWhiteSpace(text)) text = "{\"ok\":false,\"error\":\"Хаб не ответил\"}";
            return text;
        }
        catch (Exception)
        {
            return "{\"ok\":false,\"error\":\"Хаб не ответил\"}";
        }
    }

    public static string ListModels(string baseUrl, string key)
    {
        var root = (baseUrl ?? "").Trim().TrimEnd('/');
        if (root.Length == 0) return "{\"ok\":false,\"error\":\"Неверный адрес шлюза\"}";
        var address = root.EndsWith("/v1", StringComparison.OrdinalIgnoreCase) ? root + "/models" : root + "/v1/models";
        try
        {
            using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(12) };
            using var request = new HttpRequestMessage(HttpMethod.Get, address);
            if (!string.IsNullOrWhiteSpace(key))
                request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", key.Trim());
            using var response = client.Send(request);
            if (!response.IsSuccessStatusCode) return "{\"ok\":false,\"error\":\"Шлюз не отдал модели\"}";
            using var document = JsonDocument.Parse(response.Content.ReadAsStringAsync().GetAwaiter().GetResult());
            var models = new JsonArray();
            if (document.RootElement.TryGetProperty("data", out var data) && data.ValueKind == JsonValueKind.Array)
            {
                foreach (var row in data.EnumerateArray())
                {
                    if (!row.TryGetProperty("id", out var id) || id.ValueKind != JsonValueKind.String) continue;
                    var mode = row.TryGetProperty("mode", out var kind) && kind.ValueKind == JsonValueKind.String ? kind.GetString() : "";
                    models.Add(new JsonObject { ["id"] = id.GetString(), ["mode"] = mode });
                }
            }
            return new JsonObject { ["ok"] = true, ["models"] = models }.ToJsonString();
        }
        catch (Exception)
        {
            return "{\"ok\":false,\"error\":\"Список моделей недоступен\"}";
        }
    }

    public static (bool Ok, string Text) Hub(string op, string source, string query, string spec, string entry)
    {
        var python = PythonBinary();
        var script = Path.Combine(AppContext.BaseDirectory, "hub_catalog.py");
        if (python == null || !File.Exists(script))
            return (false, "Агент не найден. Установите Holix, чтобы открыть каталог.");
        var start = new ProcessStartInfo(python)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        start.ArgumentList.Add(script);
        start.ArgumentList.Add(op);
        start.ArgumentList.Add("--source");
        start.ArgumentList.Add(source);
        start.ArgumentList.Add("--query");
        start.ArgumentList.Add(query);
        start.ArgumentList.Add("--spec");
        start.ArgumentList.Add(spec);
        start.ArgumentList.Add("--id");
        start.ArgumentList.Add(entry);
        start.ArgumentList.Add("--limit");
        start.ArgumentList.Add("12");
        foreach (var pair in EnvironmentFor(Load()))
            start.Environment[pair.Key] = pair.Value;
        using var process = Process.Start(start);
        if (process == null) return (false, "Не удалось открыть каталог.");
        var stdout = process.StandardOutput.ReadToEndAsync();
        var stderr = process.StandardError.ReadToEndAsync();
        if (!process.WaitForExit(180000))
        {
            try { process.Kill(true); } catch { /* already gone */ }
            return (false, "Каталог не ответил за 3 минуты.");
        }
        var text = stdout.GetAwaiter().GetResult().Trim();
        var err = stderr.GetAwaiter().GetResult().Trim();
        try
        {
            using var document = JsonDocument.Parse(text);
            var root = document.RootElement;
            if (!root.TryGetProperty("ok", out var ok) || ok.ValueKind != JsonValueKind.True)
            {
                var message = root.TryGetProperty("error", out var error) ? error.GetString() : err;
                return (false, string.IsNullOrWhiteSpace(message) ? "Каталог не ответил." : message);
            }
            if (op == "install" || op == "remove")
            {
                var servers = new List<JsonElement>();
                if (root.TryGetProperty("servers", out var list) && list.ValueKind == JsonValueKind.Array)
                {
                    foreach (var item in list.EnumerateArray()) servers.Add(item.Clone());
                }
                MergeCatalogServers(servers);
            }
            return (true, text);
        }
        catch (JsonException)
        {
            return (false, string.IsNullOrWhiteSpace(err) ? "Каталог вернул непонятный ответ." : err);
        }
    }

    private static void MergeCatalogServers(List<JsonElement> servers)
    {
        var config = Load();
        var array = new JsonArray();
        var names = new HashSet<string>(StringComparer.Ordinal);
        var raw = (config.Mcp ?? "").Trim();
        if (raw.StartsWith("["))
        {
            if (JsonNode.Parse(raw) is JsonArray existing)
            {
                foreach (var item in existing)
                {
                    var name = item?["name"]?.ToString() ?? "";
                    if (name.Length > 0) names.Add(name);
                    if (item != null) array.Add(item.DeepClone());
                }
            }
        }
        else
        {
            foreach (var line in raw.Split('\n'))
            {
                var parts = line.Split(' ', StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 2) continue;
                var name = parts[0].TrimEnd(':');
                names.Add(name);
                var args = new JsonArray();
                for (var i = 2; i < parts.Length; i++) args.Add(parts[i]);
                array.Add(new JsonObject
                {
                    ["name"] = name,
                    ["transport"] = "stdio",
                    ["command"] = parts[1],
                    ["args"] = args,
                    ["url"] = "",
                    ["env"] = "",
                });
            }
        }
        foreach (var server in servers)
        {
            var name = server.TryGetProperty("name", out var value) ? value.GetString()?.Trim() ?? "" : "";
            if (name.Length == 0 || names.Contains(name)) continue;
            array.Add(JsonNode.Parse(server.GetRawText()));
            names.Add(name);
        }
        config.Mcp = array.ToJsonString();
        Prepare(config);
    }

    private static string InheritedHubKey()
    {
        var current = Environment.GetEnvironmentVariable("MIKROLLM_API_KEY");
        if (!string.IsNullOrWhiteSpace(current)) return current.Trim();
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        foreach (var path in new[]
        {
            Path.Combine(home, ".holix", "profiles", "default", ".env"),
            Path.Combine(home, ".holix", ".env"),
        })
        {
            if (!File.Exists(path)) continue;
            foreach (var raw in File.ReadAllLines(path))
            {
                var line = raw.Trim();
                if (!line.StartsWith("MIKROLLM_API_KEY=") || line.StartsWith("#")) continue;
                var value = line["MIKROLLM_API_KEY=".Length..].Trim().Trim('"');
                if (value.Length > 0 && !value.Contains("${")) return value;
            }
        }
        return "";
    }

    private static string? PythonBinary()
    {
        var fromEnv = Environment.GetEnvironmentVariable("HOLIX_PYTHON");
        if (!string.IsNullOrEmpty(fromEnv) && File.Exists(fromEnv)) return fromEnv;
        var holix = HolixBinary();
        if (string.IsNullOrEmpty(holix)) return null;
        var folder = Path.GetDirectoryName(holix) ?? "";
        foreach (var name in new[] { "python.exe", "python3.exe" })
        {
            var path = Path.Combine(folder, name);
            if (File.Exists(path)) return path;
        }
        return null;
    }

    private static void BootstrapOnce(string binary, Config config)
    {
        Directory.CreateDirectory(Home);
        var marker = Path.Combine(Home, ".bootstrapped");
        if (File.Exists(marker)) return;
        try
        {
            var start = new ProcessStartInfo(binary)
            {
                WorkingDirectory = Home,
                UseShellExecute = false,
                CreateNoWindow = true,
            };
            foreach (var arg in new[]
            {
                "bootstrap", "-y", "--skip-telegram", "--skip-mikrollm",
                "--skip-search", "--skip-lsp", "--profile", Profile, "--lang", "ru",
            }) start.ArgumentList.Add(arg);
            foreach (var pair in EnvironmentFor(config)) start.Environment[pair.Key] = pair.Value;
            start.Environment["HOLIX_HOME"] = Home;
            using var process = Process.Start(start);
            process?.WaitForExit(120000);
        }
        catch (Exception)
        {
        }
        File.WriteAllText(marker, "ok\n");
    }

    public static string? HolixBinary()
    {
        var env = Environment.GetEnvironmentVariable("HOLIX_BIN");
        var beside = Path.Combine(AppContext.BaseDirectory, "holix", "holix.exe");
        var next = Path.Combine(AppContext.BaseDirectory, "holix.exe");
        foreach (var path in new[] { env, beside, next })
        {
            if (!string.IsNullOrEmpty(path) && File.Exists(path)) return path;
        }
        return null;
    }
}
