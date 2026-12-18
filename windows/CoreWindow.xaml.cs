using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace HolixDialogue;

public partial class CoreWindow : Window
{
    private readonly DateTime _born = DateTime.UtcNow;
    private readonly DispatcherTimer _timer;
    private Point _down;
    private double _originX;
    private double _originY;
    private bool _dragged;
    private bool _pressed;
    private bool _speaking;
    private double _scale = 0.9;
    private double _bright = 1;
    public event Action? ToggleRequested;
    public event Action? OpenRequested;
    public event Action? SettingsRequested;
    public event Action? TextOnlyRequested;
    public event Action? Hidden;

    public CoreWindow()
    {
        InitializeComponent();
        _timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _timer.Tick += (_, _) => Draw();
        _timer.Start();
    }

    public void Restore(SettingsStore settings)
    {
        if (!double.IsNaN(settings.CoreX) && !double.IsNaN(settings.CoreY))
        {
            Left = settings.CoreX;
            Top = settings.CoreY;
            return;
        }
        var area = SystemParameters.WorkArea;
        Left = area.Right - Width - 28;
        Top = area.Top + 28;
    }

    public void Remember(SettingsStore settings)
    {
        settings.CoreX = Left;
        settings.CoreY = Top;
        settings.CoreVisible = IsVisible;
        settings.Save();
    }

    public void SetFrame(bool speaking, double scale, double bright)
    {
        _speaking = speaking;
        if (scale is > 0.4 and < 1.8) _scale = scale;
        if (bright is > 0.4 and < 2.5) _bright = bright;
    }

    private void Draw()
    {
        Stage.Children.Clear();
        var t = (DateTime.UtcNow - _born).TotalSeconds;
        var center = new Point(60, 60);
        Disc(center, 56, Color.FromArgb(210, 3, 6, 12));
        var ice = Color.FromArgb(115, 126, 240, 255);
        var gold = Color.FromArgb(_speaking ? (byte)204 : (byte)140, 232, 200, 114);
        Ring(center, 55, _speaking ? gold : ice, 1.4, new DoubleCollection { 8, 5, 2, 6 }, t / 36.0);
        Ring(center, 47, Color.FromArgb(140, 232, 200, 114), 1.2, new DoubleCollection { 1.2, 4.8 }, -t / 22.0);
        Ring(center, 38, _speaking ? gold : ice, 1.4, new DoubleCollection { 14, 6, 3, 8 }, t / 48.0);
        var glow = new RadialGradientBrush
        {
            GradientOrigin = new Point(0.5, 0.46),
            Center = new Point(0.5, 0.5),
        };
        var alpha = (byte)Math.Clamp(90 + (_bright - 1) * 180, 40, 220);
        glow.GradientStops.Add(new GradientStop(Color.FromArgb(alpha, 244, 253, 255), 0));
        glow.GradientStops.Add(new GradientStop(Color.FromArgb(180, 159, 244, 255), 0.18));
        glow.GradientStops.Add(new GradientStop(Color.FromArgb(50, 56, 168, 196), 0.46));
        glow.GradientStops.Add(new GradientStop(Color.FromArgb(0, 56, 168, 196), 0.72));
        var radius = 22 * _scale;
        var ellipse = new System.Windows.Shapes.Ellipse
        {
            Width = radius * 2,
            Height = radius * 2,
            Fill = glow,
        };
        Canvas.SetLeft(ellipse, center.X - radius);
        Canvas.SetTop(ellipse, center.Y - radius);
        Stage.Children.Add(ellipse);
    }

    private void Disc(Point center, double radius, Color color)
    {
        var ellipse = new System.Windows.Shapes.Ellipse
        {
            Width = radius * 2,
            Height = radius * 2,
            Fill = new SolidColorBrush(color),
        };
        Canvas.SetLeft(ellipse, center.X - radius);
        Canvas.SetTop(ellipse, center.Y - radius);
        Stage.Children.Add(ellipse);
    }

    private void Ring(Point center, double radius, Color color, double thickness, DoubleCollection dashes, double turns)
    {
        var ellipse = new System.Windows.Shapes.Ellipse
        {
            Width = radius * 2,
            Height = radius * 2,
            Stroke = new SolidColorBrush(color),
            StrokeThickness = thickness,
            StrokeDashArray = dashes,
            RenderTransformOrigin = new Point(0.5, 0.5),
            RenderTransform = new RotateTransform(turns * 360),
        };
        Canvas.SetLeft(ellipse, center.X - radius);
        Canvas.SetTop(ellipse, center.Y - radius);
        Stage.Children.Add(ellipse);
    }

    private void OnPress(object sender, MouseButtonEventArgs e)
    {
        _pressed = true;
        _dragged = false;
        _down = PointToScreen(e.GetPosition(this));
        _originX = Left;
        _originY = Top;
        Root.CaptureMouse();
    }

    private void OnMove(object sender, MouseEventArgs e)
    {
        if (!_pressed) return;
        var now = PointToScreen(e.GetPosition(this));
        var dx = now.X - _down.X;
        var dy = now.Y - _down.Y;
        if (Math.Abs(dx) + Math.Abs(dy) > 4) _dragged = true;
        if (!_dragged) return;
        Left = _originX + dx;
        Top = _originY + dy;
    }

    private void OnRelease(object sender, MouseButtonEventArgs e)
    {
        Root.ReleaseMouseCapture();
        _pressed = false;
        if (!_dragged) ToggleRequested?.Invoke();
    }

    private void OnMenu(object sender, MouseButtonEventArgs e)
    {
        var menu = new ContextMenu();
        menu.Items.Add(Item("Открыть Holix", () => OpenRequested?.Invoke()));
        menu.Items.Add(Item("Настройки…", () => SettingsRequested?.Invoke()));
        menu.Items.Add(Item("Только текст, без голоса", () => TextOnlyRequested?.Invoke()));
        menu.Items.Add(new Separator());
        menu.Items.Add(Item("Скрыть агента", () =>
        {
            Hide();
            Hidden?.Invoke();
        }));
        menu.IsOpen = true;
    }

    private static MenuItem Item(string title, Action action)
    {
        var item = new MenuItem { Header = title };
        item.Click += (_, _) => action();
        return item;
    }
}
