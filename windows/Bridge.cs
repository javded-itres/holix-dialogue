using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Windows;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using Windows.Devices.Geolocation;

namespace HolixDialogue;

public sealed class Bridge
{
    private static readonly Regex Digits = new(@"[^+0-9]", RegexOptions.Compiled);
    private readonly MainWindow _window;
    private readonly WebView2 _web;
    private readonly SettingsStore _settings;
    private readonly CoreWindow _core;
    private readonly GatewayProxy _proxy;
    private readonly string _site;
    private readonly System.Windows.Forms.NotifyIcon _tray;
    private string _busy = "";

    public Bridge(MainWindow window, WebView2 web, SettingsStore settings, CoreWindow core, GatewayProxy proxy, string site)
    {
        _window = window;
        _web = web;
        _settings = settings;
        _core = core;
        _proxy = proxy;
        _site = site;
        _tray = new System.Windows.Forms.NotifyIcon
        {
            Icon = System.Drawing.SystemIcons.Application,
            Visible = true,
            Text = "Holix",
        };
        _core.ToggleRequested += () => Run("window.holixCoreToggle&&window.holixCoreToggle()");
        _core.OpenRequested += () => _window.Activate();
        _core.SettingsRequested += () =>
        {
            _window.Activate();
            Run("document.getElementById('settings')?.click()");
        };
        _core.TextOnlyRequested += () => Run("window.holixSetTextOnly&&window.holixSetTextOnly()");
        _core.Hidden += () =>
        {
            _settings.CoreVisible = false;
            _core.Remember(_settings);
            Run("window.holixCoreVisible&&window.holixCoreVisible(false)");
        };
        _core.LocationChanged += (_, _) => _core.Remember(_settings);
    }

    public async Task Prepare()
    {
        var core = _web.CoreWebView2;
        core.WebMessageReceived += (_, args) => OnMessage(args.WebMessageAsJson);
        core.AddWebResourceRequestedFilter("https://holix.local/*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += OnResource;
        core.NavigationStarting += (_, args) => OpenRegister(args);
        core.NavigationCompleted += (_, _) => SyncCore();
        await core.AddScriptToExecuteOnDocumentCreatedAsync(Boot());
    }

    private static string Boot()
    {
        return """
        document.documentElement.dataset.app='native';
        document.documentElement.dataset.platform='windows';
        document.documentElement.dataset.mac='1';
        window.HolixWindows={postMessage:function(message){window.chrome.webview.postMessage(message);}};
        window.__holixProxyWait={};
        window.__holixProxyDone=function(payload){
          var wait=window.__holixProxyWait[payload.id];
          if(!wait)return;
          delete window.__holixProxyWait[payload.id];
          wait(payload);
        };
        window.fetch=(function(orig){
          return function(input,init){
            var url=typeof input==='string'?input:(input&&input.url)||'';
            var path=url;
            try{path=new URL(url,location.href).pathname;}catch(e){}
            var method=((init&&init.method)||'GET').toUpperCase();
            var proxied=method!=='GET'&&(path==='/settings'||path==='/print'||path==='/upload'||path==='/messengers'||path.indexOf('/media/')===0);
            if(!proxied)return orig(input,init);
            var headers=(init&&init.headers)||{};
            var apiKey=headers['X-API-Key']||headers['x-api-key']||'';
            var body=init&&init.body!=null?String(init.body):'';
            return new Promise(function(resolve,reject){
              var id='p'+Math.random().toString(36).slice(2);
              var timer=setTimeout(function(){reject(new Error('proxy'));},30000);
              window.__holixProxyWait[id]=function(payload){
                clearTimeout(timer);
                resolve(new Response(payload.body||'',{status:payload.status||502,headers:{'Content-Type':payload.type||'application/json'}}));
              };
              window.HolixWindows.postMessage({action:'proxy',id:id,path:path,method:method,body:body,apiKey:String(apiKey),contentType:'application/json'});
            });
          };
        })(window.fetch.bind(window));
        """;
    }

    public void ShowPage()
    {
        var source = Path.Combine(AppContext.BaseDirectory, "page.html");
        var key = JsonSerializer.Serialize(_settings.ApiKey);
        var html = File.ReadAllText(source)
            .Replace("__HOLIX_GATEWAY__", _settings.Gateway)
            .Replace("__HOLIX_PROFILE__", _settings.Profile)
            .Replace("__HOLIX_REGISTER__", RegisterPage)
            .Replace("<head>", "<head><script>try{window.__holixBoot={gateway:" + JsonSerializer.Serialize(_settings.Gateway) + ",profile:" + JsonSerializer.Serialize(_settings.Profile) + ",key:" + key + ",local:true};sessionStorage.setItem('holix_voice_key'," + key + ");}catch(e){}</script>");
        File.WriteAllText(Path.Combine(_site, "index.html"), html);
        _web.CoreWebView2.Navigate("https://holix.local/index.html");
    }

    private const string RegisterPage = "https://messengers.holix-agent.ru/register";

    private static void OpenRegister(CoreWebView2NavigationStartingEventArgs args)
    {
        if (string.IsNullOrEmpty(args.Uri)) return;
        var local = args.Uri.StartsWith("https://holix.local/", StringComparison.OrdinalIgnoreCase)
            || args.Uri.StartsWith("https://holix.local", StringComparison.OrdinalIgnoreCase);
        var register = args.Uri.Contains("/register", StringComparison.OrdinalIgnoreCase);
        if (local && !register) return;
        if (!args.Uri.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
            && !args.Uri.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return;
        args.Cancel = true;
        var target = register ? RegisterPage : args.Uri;
        Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });
    }

    private void OnResource(object? sender, CoreWebView2WebResourceRequestedEventArgs args)
    {
        var uri = new Uri(args.Request.Uri);
        if (!string.Equals(uri.Host, "holix.local", StringComparison.OrdinalIgnoreCase)) return;
        if (uri.AbsolutePath is "/" or "/index.html") return;
        var deferral = args.GetDeferral();
        var method = args.Request.Method;
        var path = uri.AbsolutePath;
        var key = Header(args.Request, "X-API-Key");
        var type = Header(args.Request, "Content-Type");
        _ = Task.Run(async () =>
        {
            var reply = await _proxy.Exchange(_settings, method, path, null, type, key);
            _window.Dispatcher.Invoke(() =>
            {
                var stream = new MemoryStream(reply.Body);
                args.Response = _web.CoreWebView2.Environment.CreateWebResourceResponse(
                    stream, reply.Status, "OK", "Content-Type: " + reply.Type);
                deferral.Complete();
            });
        });
    }

    private static string Header(CoreWebView2WebResourceRequest request, string name)
    {
        return request.Headers.Contains(name) ? request.Headers.GetHeader(name) : "";
    }

    private void OnMessage(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var body = doc.RootElement;
        var id = Text(body, "id");
        var action = Text(body, "action");
        switch (action)
        {
            case "agentsave":
                var config = LocalAgent.Load();
                var hub = Text(body, "hub");
                if (hub.Length > 0) config.Hub = hub;
                var speech = Text(body, "speechHub");
                if (speech.Length > 0) config.SpeechHub = speech;
                config.HubKey = Text(body, "hubKey");
                config.Model = Text(body, "model");
                var provider = Text(body, "provider");
                if (provider.Length > 0) config.Provider = provider;
                config.KeyEnv = Text(body, "keyEnv");
                var preset = Text(body, "preset");
                if (preset.Length > 0) config.Preset = preset;
                var tts = Text(body, "ttsModel");
                if (tts.Length > 0) config.TtsModel = tts;
                var voice = Text(body, "ttsVoice");
                if (voice.Length > 0) config.TtsVoice = voice;
                var stt = Text(body, "sttModel");
                if (stt.Length > 0) config.SttModel = stt;
                config.Mcp = Text(body, "mcp");
                var error = LocalAgent.Prepare(config);
                if (error.Length == 0)
                {
                    _settings.Gateway = LocalAgent.Gateway;
                    _settings.Profile = LocalAgent.Profile;
                    _settings.ApiKey = "";
                    _settings.Save();
                    Finish(id, true, LocalAgent.Gateway);
                }
                else Finish(id, false, error);
                return;
            case "communal":
                var communalHub = Text(body, "hub");
                var communalPath = Text(body, "path");
                var communalEmail = Text(body, "email");
                var communalCode = Text(body, "code");
                _ = Task.Run(() =>
                {
                    var text = LocalAgent.Communal(communalHub, communalPath, communalEmail, communalCode);
                    Finish(id, text.Contains("\"ok\":true") || text.Contains("\"ok\": true"), text);
                });
                return;
            case "models":
                var modelHub = Text(body, "hub");
                var modelKey = Text(body, "key");
                _ = Task.Run(() =>
                {
                    var text = LocalAgent.ListModels(modelHub, modelKey);
                    Finish(id, text.Contains("\"ok\":true"), text);
                });
                return;
            case "hub":
                var hubOp = Text(body, "op");
                var hubSource = Text(body, "source");
                var hubQuery = Text(body, "query");
                var hubSpec = Text(body, "spec");
                var hubEntry = Text(body, "entry");
                _ = Task.Run(() =>
                {
                    var result = LocalAgent.Hub(
                        hubOp.Length == 0 ? "search" : hubOp,
                        hubSource.Length == 0 ? "clawhub" : hubSource,
                        hubQuery,
                        hubSpec,
                        hubEntry);
                    Finish(id, result.Ok, result.Text);
                });
                return;
            case "agentinfo":
                var current = LocalAgent.Load();
                Finish(id, true, JsonSerializer.Serialize(current));
                return;
            case "theme":
                var lightTheme = Text(body, "mode") == "light";
                _window.Dispatcher.Invoke(() =>
                {
                    _window.Background = new System.Windows.Media.SolidColorBrush(
                        lightTheme
                            ? System.Windows.Media.Color.FromRgb(242, 242, 247)
                            : System.Windows.Media.Color.FromRgb(3, 6, 12));
                });
                return;
            case "clearcache":
                try { _ = _web.CoreWebView2?.CallDevToolsProtocolMethodAsync("Network.clearBrowserCache", "{}"); } catch (Exception) { }
                Finish(id, true, "Кэш очищен");
                return;
            case "logout":
                _settings.ApiKey = "";
                _settings.Save();
                ShowPage();
                return;
            case "checkkey":
                _ = CheckKey(Text(body, "gateway"), Text(body, "profile"), Text(body, "apiKey"), id);
                return;
            case "link":
                _settings.Gateway = Text(body, "gateway");
                _settings.Profile = Text(body, "profile");
                _settings.ApiKey = Text(body, "apiKey");
                _settings.Save();
                ShowPage();
                return;
            case "core":
                var visible = !body.TryGetProperty("visible", out var flag) || flag.ValueKind != JsonValueKind.False;
                if (visible) _core.Show();
                else _core.Hide();
                _settings.CoreVisible = visible;
                _core.Remember(_settings);
                return;
            case "voice":
                _core.SetFrame(Bool(body, "speaking"), Number(body, "scale"), Number(body, "bright"));
                return;
            case "proxy":
                ForwardProxy(body);
                return;
            case "auth":
                StartAuth(Text(body, "provider"), Text(body, "profile"), Text(body, "mode"), Text(body, "apiKey"));
                return;
            case "save":
                _ = SaveGenerated(Text(body, "token"), Text(body, "name"), Text(body, "mime"), Text(body, "folder"), id);
                return;
            case "pickfolder":
                PickFolder(id);
                return;
            case "pickfiles":
                _ = PickFiles(id);
                return;
            case "files":
                Files(Text(body, "op"), Text(body, "path"), Text(body, "text"), id);
                return;
        }
        if (_busy.Length > 0)
        {
            Finish(id, false, "Подождите, устройство занято.");
            return;
        }
        _busy = id;
        switch (action)
        {
            case "call":
                OpenScheme("tel:", Text(body, "number"), id, "Открыл набор ");
                break;
            case "sms":
                OpenSms(Text(body, "number"), Text(body, "text"), id);
                break;
            case "camera":
            case "photo":
                PickImage(id, action == "camera" ? "Снимок сделан." : "Фото выбрано.");
                break;
            case "contacts":
                PickContact(id);
                break;
            case "notify":
                Notify(Text(body, "text"), id);
                break;
            case "location":
                _ = LocateAsync(id);
                break;
            case "share":
                Share(Text(body, "text"), id);
                break;
            case "open":
                OpenLink(Text(body, "url"), id);
                break;
            default:
                Finish(id, false, "Неизвестное действие.");
                break;
        }
    }

    private void ForwardProxy(JsonElement body)
    {
        var id = Text(body, "id");
        var path = Text(body, "path");
        var method = Text(body, "method");
        var raw = Text(body, "body");
        var key = Text(body, "apiKey");
        var type = Text(body, "contentType");
        if (string.IsNullOrEmpty(method)) method = "POST";
        _ = Task.Run(async () =>
        {
            var reply = await _proxy.Exchange(_settings, method, path, Encoding.UTF8.GetBytes(raw), type, key);
            var payload = JsonSerializer.Serialize(new
            {
                id,
                status = reply.Status,
                body = Encoding.UTF8.GetString(reply.Body),
                type = reply.Type,
            });
            Run("window.__holixProxyDone&&window.__holixProxyDone(" + payload + ")");
        });
    }

    private void OpenScheme(string scheme, string number, string id, string done)
    {
        var phone = Digits.Replace(number, "");
        if (phone.Length == 0)
        {
            Finish(id, false, "Назовите номер.");
            return;
        }
        Start(scheme + phone, id, done + phone + ".");
    }

    private void OpenSms(string number, string text, string id)
    {
        var phone = Digits.Replace(number, "");
        if (phone.Length == 0)
        {
            Finish(id, false, "Назовите номер.");
            return;
        }
        var body = Uri.EscapeDataString(text);
        Start($"sms:{phone}?body={body}", id, "Открыл сообщение для " + phone + ".");
    }

    private void OpenLink(string raw, string id)
    {
        if (!Uri.TryCreate(raw, UriKind.Absolute, out var url) || url.Scheme is not ("http" or "https"))
        {
            Finish(id, false, "Нужна ссылка http или https.");
            return;
        }
        Start(url.AbsoluteUri, id, "Открыл ссылку.");
    }

    private void Start(string target, string id, string done)
    {
        try
        {
            Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });
            Finish(id, true, done);
        }
        catch (Exception)
        {
            Finish(id, false, "Система не открыла действие.");
        }
    }

    private void PickImage(string id, string done)
    {
        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Filter = "Изображения|*.png;*.jpg;*.jpeg;*.webp;*.gif",
            Title = "Holix",
        };
        if (dialog.ShowDialog(_window) != true)
        {
            Finish(id, false, "Снимок отменён.");
            return;
        }
        var bytes = File.ReadAllBytes(dialog.FileName);
        var mime = Path.GetExtension(dialog.FileName).ToLowerInvariant() switch
        {
            ".png" => "image/png",
            ".webp" => "image/webp",
            ".gif" => "image/gif",
            _ => "image/jpeg",
        };
        Finish(id, true, done, $"data:{mime};base64,{Convert.ToBase64String(bytes)}");
    }

    private void PickContact(string id)
    {
        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Filter = "Контакт|*.vcf",
            Title = "Контакт",
        };
        if (dialog.ShowDialog(_window) != true)
        {
            Finish(id, false, "Контакт не выбран.");
            return;
        }
        var name = "";
        var phone = "";
        foreach (var line in File.ReadAllLines(dialog.FileName))
        {
            if (line.StartsWith("FN", StringComparison.OrdinalIgnoreCase)) name = line.Split(':', 2).ElementAtOrDefault(1) ?? "";
            if (line.StartsWith("TEL", StringComparison.OrdinalIgnoreCase)) phone = Digits.Replace(line.Split(':', 2).ElementAtOrDefault(1) ?? "", "");
        }
        var text = (name + " " + phone).Trim();
        Finish(id, text.Length > 0, text.Length > 0 ? text : "В карточке нет имени или номера.");
    }

    private void Notify(string text, string id)
    {
        var body = text.Trim();
        if (body.Length == 0)
        {
            Finish(id, false, "Нет текста уведомления.");
            return;
        }
        _tray.BalloonTipTitle = "Holix";
        _tray.BalloonTipText = body;
        _tray.ShowBalloonTip(4000);
        Finish(id, true, "Уведомление показано.");
    }

    private async Task LocateAsync(string id)
    {
        try
        {
            var access = await Geolocator.RequestAccessAsync();
            if (access != GeolocationAccessStatus.Allowed)
            {
                Finish(id, false, "Место недоступно.");
                return;
            }
            var locator = new Geolocator { DesiredAccuracyInMeters = 100 };
            var place = await locator.GetGeopositionAsync();
            var spot = place.Coordinate.Point.Position;
            Finish(id, true, $"{spot.Latitude:0.#####}, {spot.Longitude:0.#####}");
        }
        catch (Exception)
        {
            Finish(id, false, "Место недоступно.");
        }
    }

    private void Share(string text, string id)
    {
        var body = text.Trim();
        if (body.Length == 0)
        {
            Finish(id, false, "Нечего отправить.");
            return;
        }
        System.Windows.Clipboard.SetText(body);
        Finish(id, true, "Текст скопирован.");
    }

    private async Task CheckKey(string gateway, string profile, string apiKey, string id)
    {
        var baseUrl = string.IsNullOrWhiteSpace(gateway) ? _settings.Gateway.TrimEnd('/') : gateway.Trim().TrimEnd('/');
        var name = string.IsNullOrWhiteSpace(profile) ? _settings.Profile : profile.Trim();
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
            var request = new HttpRequestMessage(HttpMethod.Get, baseUrl + "/v1/voice/settings?profile=" + Uri.EscapeDataString(name));
            if (!string.IsNullOrWhiteSpace(apiKey)) request.Headers.TryAddWithoutValidation("X-API-Key", apiKey);
            var response = await http.SendAsync(request);
            var code = (int)response.StatusCode;
            Finish(id, code == 200, code == 200 ? "ok" : code is 401 or 403 ? "rejected" : "gateway");
        }
        catch (Exception)
        {
            Finish(id, false, "gateway");
        }
    }

    private void Finish(string id, bool ok, string text, string? image = null)
    {
        if (_busy == id) _busy = "";
        var result = JsonSerializer.Serialize(new { ok, text, image });
        var idJson = JsonSerializer.Serialize(id);
        Run($"window.holixDeviceResult({idJson}, {result})");
    }

    private void SyncCore()
    {
        Run("window.holixCoreVisible&&window.holixCoreVisible(" + (_settings.CoreVisible ? "true" : "false") + ")");
    }

    private async Task PickFiles(string id)
    {
        string[]? paths = null;
        _window.Dispatcher.Invoke(() =>
        {
            var dialog = new System.Windows.Forms.OpenFileDialog
            {
                Multiselect = true,
                Filter = "Все файлы|*.*",
                Title = "Файлы"
            };
            if (dialog.ShowDialog() == System.Windows.Forms.DialogResult.OK) paths = dialog.FileNames;
        });
        if (paths == null || paths.Length == 0)
        {
            Finish(id, false, "Файлы не выбраны.");
            return;
        }
        var lines = new List<string>();
        foreach (var path in paths)
        {
            var info = new FileInfo(path);
            if (!info.Exists || info.Length == 0 || info.Length > 12_000_000) continue;
            var uploaded = await Upload(await File.ReadAllBytesAsync(path), info.Name);
            if (!string.IsNullOrEmpty(uploaded)) lines.Add(info.Name + "\t" + uploaded);
        }
        Finish(id, lines.Count > 0, lines.Count > 0 ? string.Join("\n", lines) : "Файлы не отправлены.");
    }

    private async Task<string> Upload(byte[] data, string name)
    {
        var gateway = _settings.Gateway.TrimEnd('/');
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(60) };
        if (_settings.ApiKey.Length > 0) http.DefaultRequestHeaders.Add("X-API-Key", _settings.ApiKey);
        var payload = JsonSerializer.Serialize(new { name, data = Convert.ToBase64String(data) });
        var response = await http.PostAsync(
            gateway + "/v1/voice/upload?profile=" + Uri.EscapeDataString(_settings.Profile),
            new StringContent(payload, Encoding.UTF8, "application/json"));
        var raw = await response.Content.ReadAsStringAsync();
        if (!response.IsSuccessStatusCode) return "";
        using var doc = JsonDocument.Parse(string.IsNullOrWhiteSpace(raw) ? "{}" : raw);
        return doc.RootElement.TryGetProperty("path", out var path) ? path.GetString() ?? "" : "";
    }

    private void PickFolder(string id)
    {
        _window.Dispatcher.Invoke(() =>
        {
            using var dialog = new System.Windows.Forms.FolderBrowserDialog
            {
                Description = "Папка Holix",
                UseDescriptionForTitle = true
            };
            if (dialog.ShowDialog() != System.Windows.Forms.DialogResult.OK || string.IsNullOrWhiteSpace(dialog.SelectedPath))
            {
                Finish(id, false, "Папка не выбрана.");
                return;
            }
            _settings.SaveFolder = dialog.SelectedPath;
            _settings.Save();
            Finish(id, true, dialog.SelectedPath);
        });
    }

    private async Task SaveGenerated(string token, string name, string mime, string folderHint, string id)
    {
        if (token.Length < 8 || token.Any(ch => !(char.IsLetterOrDigit(ch) || ch == '_' || ch == '-')))
        {
            Finish(id, false, "Файл не сохранён.");
            return;
        }
        try
        {
            var gateway = _settings.Gateway.TrimEnd('/');
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(60) };
            if (_settings.ApiKey.Length > 0) http.DefaultRequestHeaders.Add("X-API-Key", _settings.ApiKey);
            var bytes = await http.GetByteArrayAsync(gateway + "/v1/voice/media/" + token);
            var chosen = _settings.SaveFolder;
            var folder = Directory.Exists(chosen)
                ? chosen
                : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads", "Holix");
            Directory.CreateDirectory(folder);
            var safe = string.IsNullOrWhiteSpace(name) ? (mime.StartsWith("video/") ? "holix.mp4" : "holix.png") : name.Replace("/", "-").Replace(":", "-");
            var file = Path.Combine(folder, safe);
            await File.WriteAllBytesAsync(file, bytes);
            Finish(id, true, "Сохранено: " + file);
        }
        catch (Exception)
        {
            Finish(id, false, "Файл не сохранён.");
        }
    }

    private void Files(string op, string path, string text, string id)
    {
        try
        {
            var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            var roots = DriveInfo.GetDrives().Where(drive => drive.IsReady).Select(drive => drive.RootDirectory.FullName).ToList();
            string answer;
            if (op == "roots")
            {
                answer = string.Join("\n", roots);
            }
            else
            {
                var full = Path.GetFullPath(string.IsNullOrWhiteSpace(path) ? profile : path);
                if (!roots.Any(root => full.StartsWith(root, StringComparison.OrdinalIgnoreCase)))
                {
                    Finish(id, false, "Путь вне доступной файловой системы.");
                    return;
                }
                if (op == "list")
                {
                    var lines = Directory.EnumerateFileSystemEntries(full).Take(200).Select(item =>
                        Directory.Exists(item) ? "dir " + Path.GetFileName(item) : "file " + Path.GetFileName(item) + " " + new FileInfo(item).Length);
                    answer = string.Join("\n", lines);
                }
                else if (op == "read")
                {
                    var bytes = File.ReadAllBytes(full);
                    answer = bytes.Length > 0 && bytes.Take(12000).All(b => b == 9 || b == 10 || b == 13 || b >= 32)
                        ? System.Text.Encoding.UTF8.GetString(bytes, 0, Math.Min(bytes.Length, 12000))
                        : "Двоичный файл " + bytes.Length + " байт: " + full;
                }
                else if (op == "write")
                {
                    if (!full.StartsWith(profile, StringComparison.OrdinalIgnoreCase))
                    {
                        Finish(id, false, "Запись только в папку пользователя.");
                        return;
                    }
                    Directory.CreateDirectory(Path.GetDirectoryName(full)!);
                    File.WriteAllText(full, text);
                    answer = "Записано: " + full;
                }
                else
                {
                    answer = "";
                }
            }
            Finish(id, answer.Length > 0, answer.Length > 0 ? answer : "Файловая операция не выполнена.");
        }
        catch (Exception)
        {
            Finish(id, false, "Файловая операция не выполнена.");
        }
    }

    private void Run(string script)
    {
        _window.Dispatcher.Invoke(() => _web.CoreWebView2?.ExecuteScriptAsync(script));
    }

    private void StartAuth(string provider, string profile, string mode, string apiKey)
    {
        var chosen = provider == "google" ? "google" : "apple";
        var nonce = Guid.NewGuid().ToString("N");
        var gateway = _settings.Gateway.TrimEnd('/');
        _ = Task.Run(async () =>
        {
            var client = "";
            var apple = "";
            try
            {
                using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
                var raw = await http.GetStringAsync(gateway + "/v1/auth/providers");
                using var doc = JsonDocument.Parse(raw);
                if (doc.RootElement.TryGetProperty("google_client_id", out var id)) client = id.GetString() ?? "";
                if (doc.RootElement.TryGetProperty("apple_audience", out var aud)) apple = aud.GetString() ?? "";
            }
            catch (Exception)
            {
                _window.Dispatcher.Invoke(() => PageStatus("Шлюз не открыл вход"));
                return;
            }
            var appleClient = apple.Split(',')[0].Trim();
            if (appleClient.Length == 0) appleClient = "ai.holix.dialogue";
            _window.Dispatcher.Invoke(() =>
            {
                if (chosen == "google" && client.Length == 0)
                {
                    PageStatus("Вход через Google не настроен на шлюзе");
                    return;
                }
                var url = chosen == "google" ? GoogleUrl(client, nonce) : AppleUrl(appleClient, nonce);
                OpenAuth(url, chosen, nonce, profile, gateway, mode, apiKey);
            });
        });
    }

    private void OpenAuth(string url, string provider, string nonce, string profile, string gateway, string mode, string apiKey)
    {
        var env = _web.CoreWebView2?.Environment;
        if (env == null) return;
        var dialog = new AuthWindow { Owner = _window };
        dialog.Completed += uri =>
        {
            var token = ReadToken(uri);
            if (string.IsNullOrEmpty(token))
            {
                PageStatus("Вход отменён");
                return;
            }
            _ = Exchange(gateway, provider, token, nonce, profile, mode, apiKey);
        };
        dialog.Closed += (_, _) =>
        {
            if (!dialog.Finished) PageStatus("Вход отменён");
        };
        _ = dialog.Start(url, env);
    }

    private async Task Exchange(string gateway, string provider, string token, string nonce, string profile, string mode, string apiKey)
    {
        var linking = string.Equals(mode, "link", StringComparison.Ordinal);
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
            var payload = JsonSerializer.Serialize(new { provider, id_token = token, nonce, profile });
            var message = new HttpRequestMessage(
                HttpMethod.Post,
                gateway + (linking ? "/v1/auth/link" : "/v1/auth/session"))
            {
                Content = new StringContent(payload, Encoding.UTF8, "application/json")
            };
            if (linking && !string.IsNullOrWhiteSpace(apiKey)) message.Headers.TryAddWithoutValidation("X-API-Key", apiKey);
            var response = await http.SendAsync(message);
            var raw = await response.Content.ReadAsStringAsync();
            using var doc = JsonDocument.Parse(string.IsNullOrWhiteSpace(raw) ? "{}" : raw);
            if (linking)
            {
                var detail = doc.RootElement.TryGetProperty("detail", out var error) ? error.GetString() : null;
                PageStatus(response.IsSuccessStatusCode
                    ? (provider == "google" ? "Google привязан к профилю" : "Apple привязан к профилю")
                    : (string.IsNullOrEmpty(detail) ? "Не удалось привязать" : detail!));
                return;
            }
            var key = doc.RootElement.TryGetProperty("api_key", out var api) ? api.GetString() ?? "" : "";
            if (!response.IsSuccessStatusCode || key.Length == 0)
            {
                var detail = doc.RootElement.TryGetProperty("detail", out var error) ? error.GetString() : null;
                PageStatus(string.IsNullOrEmpty(detail) ? "Не удалось создать ключ" : detail!);
                return;
            }
            var name = doc.RootElement.TryGetProperty("profile", out var saved) ? saved.GetString() ?? profile : profile;
            _window.Dispatcher.Invoke(() =>
            {
                _settings.Gateway = gateway;
                _settings.Profile = name;
                _settings.ApiKey = key;
                _settings.Save();
                var account = JsonSerializer.Serialize(new { api_key = key, profile = name });
                Run("window.holixAccount&&window.holixAccount(" + account + ")");
            });
        }
        catch (Exception)
        {
            PageStatus("Не удалось создать ключ");
        }
    }

    private void PageStatus(string text)
    {
        Run("window.setStatus&&window.setStatus(" + JsonSerializer.Serialize(text) + ")");
    }

    private static string GoogleUrl(string client, string nonce)
    {
        return "https://accounts.google.com/o/oauth2/v2/auth"
            + "?client_id=" + Uri.EscapeDataString(client)
            + "&redirect_uri=" + Uri.EscapeDataString("holixdialogue:/oauth")
            + "&response_type=id_token"
            + "&scope=" + Uri.EscapeDataString("openid email profile")
            + "&nonce=" + Uri.EscapeDataString(Sha256(nonce));
    }

    private static string AppleUrl(string client, string nonce)
    {
        return "https://appleid.apple.com/auth/authorize"
            + "?client_id=" + Uri.EscapeDataString(client)
            + "&redirect_uri=" + Uri.EscapeDataString("holixdialogue:/oauth")
            + "&response_type=id_token"
            + "&response_mode=fragment"
            + "&scope=" + Uri.EscapeDataString("openid email")
            + "&nonce=" + Uri.EscapeDataString(Sha256(nonce));
    }

    private static string Sha256(string text)
    {
        var hash = System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes(text));
        return Convert.ToHexString(hash).ToLowerInvariant();
    }

    private static string ReadToken(Uri uri)
    {
        var query = Pair(uri.Query, "id_token");
        if (query.Length > 0) return query;
        return Pair(uri.Fragment, "id_token");
    }

    private static string Pair(string raw, string name)
    {
        var text = raw.TrimStart('?', '#');
        foreach (var part in text.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var bits = part.Split('=', 2);
            if (bits.Length == 2 && Uri.UnescapeDataString(bits[0]) == name) return Uri.UnescapeDataString(bits[1]);
        }
        return "";
    }

    private static string Text(JsonElement body, string name)
    {
        if (!body.TryGetProperty(name, out var value)) return "";
        return value.ValueKind == JsonValueKind.String ? value.GetString() ?? "" : value.ToString();
    }

    private static bool Bool(JsonElement body, string name)
    {
        if (!body.TryGetProperty(name, out var value)) return false;
        return value.ValueKind switch
        {
            JsonValueKind.True => true,
            JsonValueKind.False => false,
            JsonValueKind.String => value.GetString() is "1" or "true",
            JsonValueKind.Number => value.GetDouble() != 0,
            _ => false,
        };
    }

    private static double Number(JsonElement body, string name)
    {
        if (!body.TryGetProperty(name, out var value)) return 0;
        if (value.ValueKind == JsonValueKind.Number) return value.GetDouble();
        return double.TryParse(value.ToString(), out var number) ? number : 0;
    }
}

public sealed class AuthWindow : Window
{
    private readonly Microsoft.Web.WebView2.Wpf.WebView2 _view = new();
    public bool Finished { get; private set; }
    public event Action<Uri>? Completed;

    public AuthWindow()
    {
        Title = "Вход Holix";
        Width = 480;
        Height = 720;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        Background = System.Windows.Media.Brushes.White;
        Content = _view;
    }

    public async Task Start(string url, CoreWebView2Environment environment)
    {
        Show();
        await _view.EnsureCoreWebView2Async(environment);
        _view.CoreWebView2.NavigationStarting += (_, args) =>
        {
            if (!args.Uri.StartsWith("holixdialogue:", StringComparison.OrdinalIgnoreCase)) return;
            args.Cancel = true;
            Finished = true;
            if (Uri.TryCreate(args.Uri, UriKind.Absolute, out var callback)) Completed?.Invoke(callback);
            Close();
        };
        _view.CoreWebView2.Navigate(url);
    }
}
