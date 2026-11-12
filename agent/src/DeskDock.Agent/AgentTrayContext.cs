using System.Reflection;
using System.Runtime.InteropServices;
using DeskDock.Core.Apps;
using DeskDock.Core.Audio;
using DeskDock.Core.Configuration;
using DeskDock.Core.Display;
using DeskDock.Core.Input;
using DeskDock.Core.Media;
using DeskDock.Core.Network;
using DeskDock.Core.Security;
using DeskDock.Core.Services;
using DeskDock.Core.SystemControl;

namespace DeskDock.Agent;

/// <summary>
/// Owns the Windows tray icon, lifecycle of all DeskDock hardware engines, and the wss:// server.
/// </summary>
public sealed class AgentTrayContext : ApplicationContext
{
    private readonly NotifyIcon _trayIcon;
    private readonly WindowsAudioEngine _audioEngine;
    private readonly WindowsDisplayEngine _displayEngine;
    private readonly WindowsMediaEngine _mediaEngine;
    private readonly WindowsSystemControlEngine _systemControlEngine;
    private readonly WindowsAppLauncherEngine _appsEngine;
    private readonly DeskDockCoordinator _coordinator;
    private readonly DeskDockWebSocketServer _server;
    private readonly PairingStatusForm _statusForm;
    private readonly System.Security.Cryptography.X509Certificates.X509Certificate2 _certificate;

    private readonly Icon _customTrayIcon;
    private readonly Icon _customWindowIcon;
    private readonly SynchronizationContext? _uiSyncContext;

    private const uint EsContinuous = 0x80000000;
    private const uint EsSystemRequired = 0x00000001;

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint SetThreadExecutionState(uint esFlags);

    public AgentTrayContext(bool startMinimized)
    {
        string appDataDir = AgentStoragePaths.GetAppDataDirectory();
        var settingsStore = new AgentSettingsStore(appDataDir);
        var options = settingsStore.Load();

        _certificate = CertificateManager.LoadOrCreateCertificate(appDataDir);
        string fingerprint = CertificateManager.GetSha256Fingerprint(_certificate);
        var pairingService = new PairingService(appDataDir, fingerprint);

        _audioEngine = new WindowsAudioEngine();
        _displayEngine = new WindowsDisplayEngine();
        _mediaEngine = new WindowsMediaEngine();
        _systemControlEngine = new WindowsSystemControlEngine();

        _appsEngine = new WindowsAppLauncherEngine(appDataDir);
        var trackpadEngine = new WindowsTrackpadEngine();

        _coordinator = new DeskDockCoordinator(
            _audioEngine,
            _displayEngine,
            _mediaEngine,
            _systemControlEngine,
            _appsEngine,
            trackpadEngine,
            options.DeviceName);

        _server = new DeskDockWebSocketServer(options.Port, _certificate, pairingService, _coordinator);
        _customTrayIcon = LoadDeskDockIcon(SystemInformation.SmallIconSize);
        _customWindowIcon = LoadDeskDockIcon(SystemInformation.IconSize);
        _statusForm = new PairingStatusForm(
            options.Port,
            pairingService,
            _server,
            _customWindowIcon,
            _appsEngine,
            settingsStore);
        _uiSyncContext = SynchronizationContext.Current;

        var menu = new ContextMenuStrip
        {
            Renderer = new DarkMenuRenderer(),
            ShowImageMargin = false,
            ForeColor = Color.FromArgb(245, 245, 245),
            BackColor = Color.FromArgb(14, 14, 14),
            Font = new Font("Segoe UI", 9.5f),
            Padding = new Padding(4)
        };
        menu.Items.Add("Open Pairing && Status", null, (_, _) => ShowStatusWindow());
        menu.Items.Add("Refresh Pairing PIN", null, (_, _) =>
        {
            pairingService.RotatePin();
            _statusForm.RefreshView();
        });
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Exit DeskDock", null, (_, _) => _ = ShutdownAsync());

        _trayIcon = new NotifyIcon
        {
            Icon = _customTrayIcon,
            Text = FormatTrayText($"DeskDock • {_server.HostName}"),
            ContextMenuStrip = menu,
            Visible = true
        };
        _trayIcon.DoubleClick += (_, _) => ShowStatusWindow();

        _server.ConnectedClientCountChanged += (_, count) =>
        {
            UpdateSystemAwakeState(count > 0);
            _trayIcon.Text = FormatTrayText($"DeskDock • {_server.HostName} ({count} connected)");
            if (!_statusForm.IsDisposed && _statusForm.IsHandleCreated)
            {
                _statusForm.BeginInvoke(_statusForm.RefreshView);
            }
        };

        _server.HostNameChanged += (_, hostName) =>
        {
            _trayIcon.Text = FormatTrayText($"DeskDock • {hostName} ({_server.ConnectedClientCount} connected)");
        };

        if (!startMinimized)
        {
            ShowStatusWindow();
        }

        _ = StartServerAsync();
    }

    private async Task StartServerAsync()
    {
        try
        {
            await _server.StartAsync();
            if (!_statusForm.IsDisposed && _statusForm.IsHandleCreated)
            {
                _statusForm.BeginInvoke(_statusForm.RefreshView);
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                $"DeskDock Agent failed to start WebSocket listener: {ex.Message}",
                "DeskDock Error",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
        }
    }

    private void ShowStatusWindow()
    {
        if (!_statusForm.Visible)
        {
            _statusForm.Show();
        }

        _statusForm.WindowState = FormWindowState.Normal;
        _statusForm.Activate();
        _statusForm.RefreshView();
    }

    private void UpdateSystemAwakeState(bool keepSystemAwake)
    {
        void Apply()
        {
            // Keep Windows awake (network + media/trackpad) while allowing the display to turn off.
            _ = SetThreadExecutionState(keepSystemAwake ? (EsContinuous | EsSystemRequired) : EsContinuous);
        }

        if (_uiSyncContext is not null)
        {
            _uiSyncContext.Post(_ => Apply(), null);
        }
        else
        {
            Apply();
        }
    }

    private async Task ShutdownAsync()
    {
        _ = SetThreadExecutionState(EsContinuous);
        _trayIcon.Visible = false;
        try
        {
            await _server.DisposeAsync();
        }
        catch
        {
            // Ignore shutdown server errors.
        }

        _coordinator.Dispose();
        _appsEngine.Dispose();
        _mediaEngine.Dispose();
        _audioEngine.Dispose();
        _certificate.Dispose();
        _statusForm.Dispose();
        _trayIcon.Dispose();
        _customTrayIcon.Dispose();
        _customWindowIcon.Dispose();
        ExitThread();
    }

    private static Icon LoadDeskDockIcon(Size targetSize)
    {
        try
        {
            using Stream? stream = Assembly.GetExecutingAssembly()
                .GetManifestResourceStream("DeskDock.Agent.Assets.deskdock.ico");
            if (stream is not null)
            {
                return new Icon(stream, targetSize);
            }
        }
        catch
        {
            // Fall through to executable icon / generated fallback.
        }

        try
        {
            string? exePath = Environment.ProcessPath;
            if (!string.IsNullOrWhiteSpace(exePath) && File.Exists(exePath))
            {
                using Icon? associated = Icon.ExtractAssociatedIcon(exePath);
                if (associated is not null)
                {
                    return new Icon(associated, targetSize);
                }
            }
        }
        catch
        {
            // Fall through to generated fallback icon.
        }

        return CreateWhiteMonochromeIcon(targetSize);
    }

    private static Icon CreateWhiteMonochromeIcon(Size targetSize)
    {
        int w = Math.Max(16, targetSize.Width);
        int h = Math.Max(16, targetSize.Height);
        using var bmp = new Bitmap(w, h);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);

            float sx = w / 32f;
            float sy = h / 32f;
            using var bgBrush = new SolidBrush(Color.FromArgb(14, 14, 14));
            using var borderPen = new Pen(Color.FromArgb(245, 245, 245), Math.Max(1.5f, 2f * sx));
            using var whitePen = new Pen(Color.White, Math.Max(1.8f, 2.4f * sx));
            using var whiteBrush = new SolidBrush(Color.White);

            g.FillRectangle(bgBrush, 2f * sx, 4f * sy, 28f * sx, 20f * sy);
            g.DrawRectangle(whitePen, 3f * sx, 5f * sy, 26f * sx, 17f * sy);
            g.DrawLine(whitePen, 16f * sx, 22f * sy, 16f * sx, 27f * sy);
            g.FillRectangle(whiteBrush, 9f * sx, 26f * sy, 14f * sx, Math.Max(2f, 2.5f * sy));
            g.DrawRectangle(borderPen, 3f * sx, 5f * sy, 26f * sx, 17f * sy);
        }

        IntPtr hIcon = bmp.GetHicon();
        try
        {
            return (Icon)Icon.FromHandle(hIcon).Clone();
        }
        finally
        {
            DestroyIcon(hIcon);
        }
    }

    private static string FormatTrayText(string text) =>
        text.Length <= 63 ? text : $"{text[..60]}...";

    [System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
    [return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    private sealed class DarkMenuRenderer : ToolStripProfessionalRenderer
    {
        public DarkMenuRenderer() : base(new DarkColorTable())
        {
            RoundedEdges = true;
        }

        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
        {
            e.TextColor = Color.FromArgb(245, 247, 252);
            base.OnRenderItemText(e);
        }

        protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e)
        {
            int y = e.Item.Height / 2;
            using var pen = new Pen(Color.FromArgb(44, 44, 44));
            e.Graphics.DrawLine(pen, 8, y, e.Item.Width - 8, y);
        }
    }

    private sealed class DarkColorTable : ProfessionalColorTable
    {
        private static readonly Color Bg = Color.FromArgb(14, 14, 14);
        private static readonly Color Hover = Color.FromArgb(34, 34, 34);
        private static readonly Color Border = Color.FromArgb(46, 46, 46);

        public override Color ToolStripDropDownBackground => Bg;
        public override Color MenuBorder => Border;
        public override Color MenuItemBorder => Border;
        public override Color MenuItemSelected => Hover;
        public override Color MenuItemSelectedGradientBegin => Hover;
        public override Color MenuItemSelectedGradientEnd => Hover;
        public override Color ImageMarginGradientBegin => Bg;
        public override Color ImageMarginGradientMiddle => Bg;
        public override Color ImageMarginGradientEnd => Bg;
    }
}

