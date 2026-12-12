using System.Windows;

namespace HolixDialogue;

public partial class App : Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        var settings = new SettingsStore();
        var core = new CoreWindow();
        core.Restore(settings);
        var window = new MainWindow(settings, core);
        MainWindow = window;
        window.Show();
        if (settings.CoreVisible)
        {
            core.Show();
        }
    }
}
