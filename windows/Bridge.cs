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
            var proxied=method!=='GET'&&(path==='/settings'||path==='/print'||path.indexOf('/media/')===0);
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
            .Replace("<head>", "<head><script>try{sessionStorage.setItem('holix_voice_key'," + key + ");}catch(e){}</script>");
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
                StartAuth(Text(body, "provider"), Text(body, "profile"));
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

    private void Run(string script)
    {
        _window.Dispatcher.Invoke(() => _web.CoreWebView2?.ExecuteScriptAsync(script));
    }

    private void StartAuth(string provider, string profile)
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
                OpenAuth(url, chosen, nonce, profile, gateway);
            });
        });
    }

    private void OpenAuth(string url, string provider, string nonce, string profile, string gateway)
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
            _ = Exchange(gateway, provider, token, nonce, profile);
        };
        dialog.Closed += (_, _) =>
        {
            if (!dialog.Finished) PageStatus("Вход отменён");
        };
        _ = dialog.Start(url, env);
    }

    private async Task Exchange(string gateway, string provider, string token, string nonce, string profile)
    {
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
            var payload = JsonSerializer.Serialize(new { provider, id_token = token, nonce, profile });
            var response = await http.PostAsync(
                gateway + "/v1/auth/session",
                new StringContent(payload, Encoding.UTF8, "application/json"));
            var raw = await response.Content.ReadAsStringAsync();
            using var doc = JsonDocument.Parse(string.IsNullOrWhiteSpace(raw) ? "{}" : raw);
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
