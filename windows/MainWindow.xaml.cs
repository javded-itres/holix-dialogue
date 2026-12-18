using System.IO;
using System.Windows;
using Microsoft.Web.WebView2.Core;

namespace HolixDialogue;

public partial class MainWindow : Window
{
    private readonly SettingsStore _settings;
    private readonly CoreWindow _core;
    private readonly GatewayProxy _proxy = new();
    private Bridge? _bridge;

    public MainWindow(SettingsStore settings, CoreWindow core)
    {
        _settings = settings;
        _core = core;
        InitializeComponent();
        LocalAgent.Prepare();
        Loaded += async (_, _) => await Start();
        Closed += (_, _) =>
        {
            _core.Hide();
            Application.Current.Shutdown();
        };
    }

    private async Task Start()
    {
        var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "HolixDialogue", "WebView2");
        var env = await CoreWebView2Environment.CreateAsync(null, data);
        await Web.EnsureCoreWebView2Async(env);
        var core = Web.CoreWebView2;
        core.Settings.IsStatusBarEnabled = false;
        core.Settings.AreDefaultContextMenusEnabled = false;
        core.PermissionRequested += (_, args) =>
        {
            if (args.PermissionKind is CoreWebView2PermissionKind.Microphone or CoreWebView2PermissionKind.Camera)
            {
                args.State = CoreWebView2PermissionState.Allow;
            }
        };
        var site = Path.Combine(Path.GetTempPath(), "HolixDialogue");
        Directory.CreateDirectory(site);
        core.SetVirtualHostNameToFolderMapping("holix.local", site, CoreWebView2HostResourceAccessKind.Deny);
        _bridge = new Bridge(this, Web, _settings, _core, _proxy, site);
        await _bridge.Prepare();
        _bridge.ShowPage();
    }
}
