using System.ComponentModel;
using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using DeskDock.Core.Apps;
using DeskDock.Core.Configuration;
using DeskDock.Core.Network;
using DeskDock.Core.Security;
using DeskDock.Core.SystemControl;
using QRCoder;

namespace DeskDock.Agent;

/// <summary>
/// Architectural monochrome black-and-white companion console for Windows.
/// </summary>
public sealed class PairingStatusForm : Form
{
    private const int DwmwaUseImmersiveDarkMode = 20;
    private const int DwmwaCaptionColor = 35;

    private static readonly Color BgWindow = Color.FromArgb(0, 0, 0);
    private static readonly Color BgChrome = Color.FromArgb(8, 8, 8);
    private static readonly Color BgInput = Color.FromArgb(12, 12, 12);
    private static readonly Color BgButton = Color.FromArgb(20, 20, 20);
    private static readonly Color BgButtonHover = Color.FromArgb(34, 34, 34);
    private static readonly Color Hairline = Color.FromArgb(32, 32, 32);
    private static readonly Color BorderInput = Color.FromArgb(46, 46, 46);
    private static readonly Color PureWhite = Color.FromArgb(255, 255, 255);
    private static readonly Color WhiteHover = Color.FromArgb(228, 228, 228);
    private static readonly Color TextPrimary = Color.FromArgb(245, 245, 245);
    private static readonly Color TextSecondary = Color.FromArgb(156, 156, 156);
    private static readonly Color TextMuted = Color.FromArgb(104, 104, 104);

    private readonly int _port;
    private readonly PairingService _pairingService;
    private readonly DeskDockWebSocketServer _server;
    private readonly WindowsAppLauncherEngine? _appsEngine;
    private readonly AgentSettingsStore? _settingsStore;

    private readonly Label _statusLabel;
    private readonly Panel _statusDot;
    private readonly Label _endpointLabel;
    private readonly TextBox _deviceNameInput;
    private readonly FlatButton _saveDeviceNameBtn;
    private readonly Label _deviceNameFeedbackLabel;
    private readonly System.Windows.Forms.Timer _savedFeedbackTimer;
    private readonly Label _pinLabel;
    private readonly Label _pinExpiryLabel;
    private readonly Label _pairedCountLabel;
    private readonly Label _emptyDevicesLabel;
    private readonly PictureBox _qrPictureBox;
    private readonly Label _qrDeviceNameLabel;
    private readonly ListBox _pairedDevicesList;
    private readonly FlatButton _revokeBtn;
    private readonly TextBox _customAppNameInput;
    private readonly TextBox _customAppPathInput;
    private readonly FlatButton _addCustomAppBtn;
    private readonly FlatButton _removeCustomAppBtn;
    private readonly Label _customAppsCountLabel;
    private readonly Label _emptyCustomAppsLabel;
    private readonly ListBox _customAppsList;
    private readonly MinimalCheckControl _startupCheck;
    private readonly System.Windows.Forms.Timer _refreshTimer;
    private readonly Bitmap? _headerLogoBitmap;
    private readonly Font _listTitleFont = new("Segoe UI Semibold", 9f);
    private readonly Font _listMetaFont = new("Segoe UI", 8.25f);

    private string? _lastQrPayload;
    private bool _serverHealthy = true;

    public PairingStatusForm(
        int port,
        PairingService pairingService,
        DeskDockWebSocketServer server,
        Icon? appIcon = null,
        WindowsAppLauncherEngine? appsEngine = null,
        AgentSettingsStore? settingsStore = null)
    {
        _port = port;
        _pairingService = pairingService;
        _server = server;
        _appsEngine = appsEngine;
        _settingsStore = settingsStore;

        if (appIcon is not null)
        {
            Icon = appIcon;
            ShowIcon = true;
            _headerLogoBitmap = appIcon.ToBitmap();
        }

        SuspendLayout();
        DoubleBuffered = true;
        AutoScaleMode = AutoScaleMode.None;
        Text = "DeskDock";
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        ClientSize = new Size(740, 560);
        BackColor = BgWindow;
        ForeColor = TextPrimary;
        Font = new Font("Segoe UI", 9.25f);

        // Top monochrome bar
        var headerBar = new Panel
        {
            Location = new Point(0, 0),
            Size = new Size(740, 48),
            BackColor = BgChrome
        };
        headerBar.Paint += (_, e) =>
        {
            using var pen = new Pen(Hairline, 1f);
            e.Graphics.DrawLine(pen, 0, 47, 740, 47);
        };

        var emblem = new PictureBox
        {
            Image = _headerLogoBitmap,
            Location = new Point(20, 12),
            Size = new Size(24, 24),
            SizeMode = PictureBoxSizeMode.Zoom,
            BackColor = BgChrome
        };

        var title = new Label
        {
            Text = "DeskDock",
            Font = new Font("Segoe UI Semibold", 11.5f),
            ForeColor = PureWhite,
            Location = new Point(50, 13),
            AutoSize = true,
            BackColor = BgChrome
        };

        _statusDot = new Panel
        {
            Location = new Point(144, 21),
            Size = new Size(6, 6),
            BackColor = BgChrome
        };
        _statusDot.Paint += (_, e) =>
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using var brush = new SolidBrush(_serverHealthy ? PureWhite : TextMuted);
            e.Graphics.FillEllipse(brush, 0, 0, 5, 5);
        };

        _statusLabel = new Label
        {
            Location = new Point(156, 15),
            Size = new Size(254, 18),
            Font = new Font("Segoe UI", 8.5f),
            ForeColor = TextSecondary,
            UseMnemonic = false,
            BackColor = BgChrome
        };

        _endpointLabel = new Label
        {
            Location = new Point(420, 15),
            Size = new Size(298, 18),
            Font = new Font("Consolas", 8.75f),
            ForeColor = TextMuted,
            TextAlign = ContentAlignment.MiddleRight,
            AutoEllipsis = true,
            UseMnemonic = false,
            BackColor = BgChrome
        };

        headerBar.Controls.AddRange([emblem, title, _statusDot, _statusLabel, _endpointLabel]);

        // Vertical structural divider between Left Workspace (0..472) and Right Pairing Column (473..740)
        var columnDivider = new Panel
        {
            Location = new Point(472, 48),
            Size = new Size(1, 466),
            BackColor = Hairline
        };

        // ---- Left Workspace ----
        // 1. Device Name
        var deviceNameLabel = new Label
        {
            Text = "Device Name",
            Font = new Font("Segoe UI Semibold", 9.5f),
            ForeColor = PureWhite,
            Location = new Point(22, 62),
            AutoSize = true,
            BackColor = BgWindow
        };

        _deviceNameFeedbackLabel = new Label
        {
            Text = "Shown on phone",
            Font = new Font("Segoe UI", 8.25f),
            ForeColor = TextMuted,
            Location = new Point(240, 63),
            Size = new Size(212, 16),
            TextAlign = ContentAlignment.MiddleRight,
            UseMnemonic = false,
            BackColor = BgWindow
        };

        var deviceNameBox = new SharpInputFrame
        {
            Location = new Point(22, 88),
            Size = new Size(346, 32),
            BackColor = BgInput,
            BorderColor = BorderInput,
            Padding = new Padding(10, 7, 10, 4)
        };
        _deviceNameInput = new TextBox
        {
            Dock = DockStyle.Fill,
            BorderStyle = BorderStyle.None,
            BackColor = BgInput,
            ForeColor = PureWhite,
            Font = new Font("Segoe UI", 9.5f),
            MaxLength = 40,
            PlaceholderText = Environment.MachineName,
            Text = _server.HostName,
            TabIndex = 1
        };
        _deviceNameInput.KeyDown += (_, e) =>
        {
            if (e.KeyCode == Keys.Enter)
            {
                e.SuppressKeyPress = true;
                SaveDeviceName();
            }
        };
        deviceNameBox.Controls.Add(_deviceNameInput);

        _saveDeviceNameBtn = new FlatButton
        {
            Text = "Save",
            Location = new Point(376, 88),
            Size = new Size(76, 32),
            FillColor = PureWhite,
            HoverColor = WhiteHover,
            BorderColor = PureWhite,
            ForeColor = Color.Black,
            Font = new Font("Segoe UI Semibold", 9f),
            TabStop = true
        };
        _saveDeviceNameBtn.Click += (_, _) => SaveDeviceName();

        var divider1 = new Panel
        {
            Location = new Point(22, 134),
            Size = new Size(430, 1),
            BackColor = Hairline
        };

        // 2. Paired Devices
        var pairedTitle = new Label
        {
            Text = "Paired Devices",
            Font = new Font("Segoe UI Semibold", 9.5f),
            ForeColor = PureWhite,
            Location = new Point(22, 148),
            AutoSize = true,
            BackColor = BgWindow
        };

        _pairedCountLabel = new Label
        {
            Font = new Font("Segoe UI", 8.5f),
            ForeColor = TextMuted,
            Location = new Point(332, 149),
            Size = new Size(120, 18),
            TextAlign = ContentAlignment.MiddleRight,
            UseMnemonic = false,
            BackColor = BgWindow
        };

        var devicesListBox = new SharpInputFrame
        {
            Location = new Point(22, 174),
            Size = new Size(430, 78),
            BackColor = BgInput,
            BorderColor = Hairline,
            Padding = new Padding(4)
        };

        _pairedDevicesList = new ListBox
        {
            Dock = DockStyle.Fill,
            BackColor = BgInput,
            ForeColor = TextPrimary,
            BorderStyle = BorderStyle.None,
            DrawMode = DrawMode.OwnerDrawFixed,
            ItemHeight = 32,
            IntegralHeight = false
        };
        _pairedDevicesList.DrawItem += OnDrawDeviceItem;
        _pairedDevicesList.SelectedIndexChanged += (_, _) => UpdateActionStates();

        _emptyDevicesLabel = new Label
        {
            Text = "No paired devices yet.",
            Dock = DockStyle.Fill,
            TextAlign = ContentAlignment.MiddleCenter,
            Font = new Font("Segoe UI", 8.5f),
            ForeColor = TextMuted,
            BackColor = BgInput,
            Visible = false
        };
        devicesListBox.Controls.AddRange([_emptyDevicesLabel, _pairedDevicesList]);

        _revokeBtn = new FlatButton
        {
            Text = "Revoke",
            Location = new Point(22, 260),
            Size = new Size(92, 28),
            FillColor = BgButton,
            HoverColor = BgButtonHover,
            BorderColor = BorderInput,
            ForeColor = TextPrimary,
            Font = new Font("Segoe UI", 8.75f)
        };
        _revokeBtn.Click += (_, _) =>
        {
            if (_pairedDevicesList.SelectedItem is PairedDeviceDisplayItem item)
            {
                _pairingService.RevokeDevice(item.Record.DeviceId);
                RefreshView();
            }
        };

        var firewallBtn = new FlatButton
        {
            Text = "Allow Firewall (LAN)",
            Location = new Point(284, 260),
            Size = new Size(168, 28),
            FillColor = BgButton,
            HoverColor = BgButtonHover,
            BorderColor = BorderInput,
            ForeColor = TextPrimary,
            Font = new Font("Segoe UI", 8.75f)
        };
        firewallBtn.Click += (_, _) => PromptAddFirewallRule();

        var divider2 = new Panel
        {
            Location = new Point(22, 302),
            Size = new Size(430, 1),
            BackColor = Hairline
        };

        // 3. Custom Apps (.exe)
        var customAppsTitle = new Label
        {
            Text = "Custom Apps",
            Font = new Font("Segoe UI Semibold", 9.5f),
            ForeColor = PureWhite,
            Location = new Point(22, 316),
            AutoSize = true,
            BackColor = BgWindow
        };

        _customAppsCountLabel = new Label
        {
            Font = new Font("Segoe UI", 8.5f),
            ForeColor = TextMuted,
            Location = new Point(332, 317),
            Size = new Size(120, 18),
            TextAlign = ContentAlignment.MiddleRight,
            UseMnemonic = false,
            BackColor = BgWindow
        };

        var appNameWrap = new SharpInputFrame
        {
            Location = new Point(22, 342),
            Size = new Size(116, 30),
            BackColor = BgInput,
            BorderColor = BorderInput,
            Padding = new Padding(8, 6, 8, 4)
        };
        _customAppNameInput = new TextBox
        {
            Dock = DockStyle.Fill,
            BorderStyle = BorderStyle.None,
            BackColor = BgInput,
            ForeColor = PureWhite,
            Font = new Font("Segoe UI", 9f),
            PlaceholderText = "Name"
        };
        appNameWrap.Controls.Add(_customAppNameInput);

        var appPathWrap = new SharpInputFrame
        {
            Location = new Point(144, 342),
            Size = new Size(176, 30),
            BackColor = BgInput,
            BorderColor = BorderInput,
            Padding = new Padding(8, 6, 8, 4)
        };
        _customAppPathInput = new TextBox
        {
            Dock = DockStyle.Fill,
            BorderStyle = BorderStyle.None,
            BackColor = BgInput,
            ForeColor = PureWhite,
            Font = new Font("Segoe UI", 9f),
            PlaceholderText = @"Path to .exe"
        };
        appPathWrap.Controls.Add(_customAppPathInput);

        var browseBtn = new FlatButton
        {
            Text = "Browse",
            Location = new Point(326, 342),
            Size = new Size(62, 30),
            FillColor = BgButton,
            HoverColor = BgButtonHover,
            BorderColor = BorderInput,
            ForeColor = TextPrimary,
            Font = new Font("Segoe UI", 8.75f)
        };
        browseBtn.Click += (_, _) => BrowseCustomExecutable();

        _addCustomAppBtn = new FlatButton
        {
            Text = "Add",
            Location = new Point(394, 342),
            Size = new Size(58, 30),
            FillColor = PureWhite,
            HoverColor = WhiteHover,
            BorderColor = PureWhite,
            ForeColor = Color.Black,
            Font = new Font("Segoe UI Semibold", 8.75f)
        };
        _addCustomAppBtn.Click += async (_, _) => await AddCustomExecutableAsync();

        var customListBox = new SharpInputFrame
        {
            Location = new Point(22, 380),
            Size = new Size(430, 86),
            BackColor = BgInput,
            BorderColor = Hairline,
            Padding = new Padding(4)
        };

        _customAppsList = new ListBox
        {
            Dock = DockStyle.Fill,
            BackColor = BgInput,
            ForeColor = TextPrimary,
            BorderStyle = BorderStyle.None,
            DrawMode = DrawMode.OwnerDrawFixed,
            ItemHeight = 28,
            IntegralHeight = false
        };
        _customAppsList.DrawItem += OnDrawCustomAppItem;
        _customAppsList.SelectedIndexChanged += (_, _) => UpdateActionStates();

        _emptyCustomAppsLabel = new Label
        {
            Text = "No custom .exe entries added.",
            Dock = DockStyle.Fill,
            TextAlign = ContentAlignment.MiddleCenter,
            Font = new Font("Segoe UI", 8.5f),
            ForeColor = TextMuted,
            BackColor = BgInput,
            Visible = false
        };
        customListBox.Controls.AddRange([_emptyCustomAppsLabel, _customAppsList]);

        _removeCustomAppBtn = new FlatButton
        {
            Text = "Remove",
            Location = new Point(368, 474),
            Size = new Size(84, 28),
            FillColor = BgButton,
            HoverColor = BgButtonHover,
            BorderColor = BorderInput,
            ForeColor = TextPrimary,
            Font = new Font("Segoe UI", 8.75f)
        };
        _removeCustomAppBtn.Click += async (_, _) => await RemoveSelectedCustomAppAsync();

        // ---- Right Pairing Column (473..740) ----
        var pairHeading = new Label
        {
            Text = "Pair Device",
            Font = new Font("Segoe UI Semibold", 10f),
            ForeColor = PureWhite,
            Location = new Point(496, 62),
            AutoSize = true,
            BackColor = BgWindow
        };

        var rotatePinBtn = new FlatButton
        {
            Text = "Refresh PIN",
            Location = new Point(628, 59),
            Size = new Size(88, 26),
            FillColor = BgButton,
            HoverColor = BgButtonHover,
            BorderColor = BorderInput,
            ForeColor = TextPrimary,
            Font = new Font("Segoe UI", 8.5f)
        };
        rotatePinBtn.Click += (_, _) =>
        {
            _pairingService.RotatePin();
            RefreshView();
        };

        _pinLabel = new Label
        {
            Font = new Font("Consolas", 28f, FontStyle.Bold),
            ForeColor = PureWhite,
            Location = new Point(493, 94),
            Size = new Size(224, 42),
            TextAlign = ContentAlignment.MiddleLeft,
            BackColor = BgWindow
        };

        _pinExpiryLabel = new Label
        {
            Location = new Point(496, 138),
            Size = new Size(220, 18),
            Font = new Font("Segoe UI", 8.25f),
            ForeColor = TextMuted,
            BackColor = BgWindow
        };

        var qrBoxFrame = new SharpInputFrame
        {
            Location = new Point(496, 174),
            Size = new Size(220, 220),
            BackColor = PureWhite,
            BorderColor = PureWhite,
            Padding = new Padding(8)
        };

        _qrPictureBox = new PictureBox
        {
            Dock = DockStyle.Fill,
            SizeMode = PictureBoxSizeMode.Zoom,
            BackColor = PureWhite
        };
        qrBoxFrame.Controls.Add(_qrPictureBox);

        _qrDeviceNameLabel = new Label
        {
            Location = new Point(496, 408),
            Size = new Size(220, 20),
            Font = new Font("Segoe UI Semibold", 9.5f),
            ForeColor = PureWhite,
            TextAlign = ContentAlignment.MiddleCenter,
            AutoEllipsis = true,
            UseMnemonic = false,
            BackColor = BgWindow
        };

        var qrHint = new Label
        {
            Text = "Open DeskDock -> Pair PC -> Scan QR",
            Location = new Point(486, 430),
            Size = new Size(240, 20),
            TextAlign = ContentAlignment.MiddleCenter,
            Font = new Font("Segoe UI", 8.25f),
            ForeColor = TextMuted,
            UseMnemonic = false,
            BackColor = BgWindow
        };

        // Footer bar
        var footerBar = new Panel
        {
            Location = new Point(0, 514),
            Size = new Size(740, 46),
            BackColor = BgChrome
        };
        footerBar.Paint += (_, e) =>
        {
            using var pen = new Pen(Hairline, 1f);
            e.Graphics.DrawLine(pen, 0, 0, 740, 0);
        };

        _startupCheck = new MinimalCheckControl
        {
            Location = new Point(22, 15),
            Size = new Size(16, 16),
            Checked = WindowsStartupManager.IsEnabled()
        };
        _startupCheck.CheckedChanged += (_, _) => ApplyStartupPreference(_startupCheck.Checked);

        var startupLabel = new Label
        {
            Text = "Launch automatically on Windows startup",
            Location = new Point(46, 14),
            AutoSize = true,
            ForeColor = TextSecondary,
            BackColor = BgChrome,
            Cursor = Cursors.Hand,
            Font = new Font("Segoe UI", 8.75f)
        };
        startupLabel.Click += (_, _) => _startupCheck.Checked = !_startupCheck.Checked;

        var trayHint = new Label
        {
            Text = "Closing hides to tray",
            Location = new Point(520, 14),
            Size = new Size(198, 18),
            TextAlign = ContentAlignment.MiddleRight,
            Font = new Font("Segoe UI", 8.25f),
            ForeColor = TextMuted,
            BackColor = BgChrome
        };

        footerBar.Controls.AddRange([_startupCheck, startupLabel, trayHint]);

        Controls.AddRange(
        [
            headerBar, columnDivider, footerBar,
            deviceNameLabel, _deviceNameFeedbackLabel, deviceNameBox, _saveDeviceNameBtn, divider1,
            pairedTitle, _pairedCountLabel, devicesListBox, _revokeBtn, firewallBtn, divider2,
            customAppsTitle, _customAppsCountLabel, appNameWrap, appPathWrap, browseBtn, _addCustomAppBtn, customListBox, _removeCustomAppBtn,
            pairHeading, rotatePinBtn, _pinLabel, _pinExpiryLabel, qrBoxFrame, _qrDeviceNameLabel, qrHint
        ]);

        ResumeLayout(false);
        PerformLayout();

        _savedFeedbackTimer = new System.Windows.Forms.Timer { Interval = 2200 };
        _savedFeedbackTimer.Tick += (_, _) =>
        {
            _savedFeedbackTimer.Stop();
            _deviceNameFeedbackLabel.Text = "Shown on phone";
            _deviceNameFeedbackLabel.ForeColor = TextMuted;
        };

        _refreshTimer = new System.Windows.Forms.Timer { Interval = 1000 };
        _refreshTimer.Tick += (_, _) => RefreshView();
        _refreshTimer.Start();

        Shown += (_, _) =>
        {
            // Clear initial TextBox selection highlight so the monochrome input opens cleanly.
            ActiveControl = null;
            _deviceNameInput.SelectionLength = 0;
        };

        FormClosing += OnFormClosing;
        RefreshView();
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        TryEnableDarkTitleBar();
    }

    private void TryEnableDarkTitleBar()
    {
        try
        {
            int useDark = 1;
            _ = DwmSetWindowAttribute(Handle, DwmwaUseImmersiveDarkMode, ref useDark, sizeof(int));

            int captionBgr = (BgWindow.B << 16) | (BgWindow.G << 8) | BgWindow.R;
            _ = DwmSetWindowAttribute(Handle, DwmwaCaptionColor, ref captionBgr, sizeof(int));
        }
        catch
        {
            // Ignore on older Windows versions lacking DWM dark attributes.
        }
    }

    private void SaveDeviceName()
    {
        string raw = _deviceNameInput.Text.Trim();
        string? configured = string.IsNullOrWhiteSpace(raw) ? null : raw;
        string resolved = AgentOptions.ResolveDeviceName(configured);

        if (_settingsStore is not null)
        {
            var current = _settingsStore.Load();
            _settingsStore.Save(current with { DeviceName = configured });
        }

        _server.UpdateHostName(configured);
        _deviceNameInput.Text = resolved;
        _deviceNameInput.SelectionStart = resolved.Length;

        _deviceNameFeedbackLabel.Text = "Saved";
        _deviceNameFeedbackLabel.ForeColor = PureWhite;
        _savedFeedbackTimer.Stop();
        _savedFeedbackTimer.Start();

        RefreshView();
    }

    private void ApplyStartupPreference(bool enabled)
    {
        try
        {
            WindowsStartupManager.SetEnabled(enabled);
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, "Startup Configuration", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private void OnDrawDeviceItem(object? sender, DrawItemEventArgs e)
    {
        if (e.Index < 0 || e.Index >= _pairedDevicesList.Items.Count)
        {
            return;
        }

        if (_pairedDevicesList.Items[e.Index] is not PairedDeviceDisplayItem item)
        {
            return;
        }

        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;

        bool selected = (e.State & DrawItemState.Selected) == DrawItemState.Selected;
        using (var bgBrush = new SolidBrush(selected ? Color.FromArgb(26, 26, 26) : BgInput))
        {
            g.FillRectangle(bgBrush, e.Bounds);
        }

        if (e.Index > 0)
        {
            using var sepPen = new Pen(Hairline, 1f);
            g.DrawLine(sepPen, e.Bounds.X + 4, e.Bounds.Y, e.Bounds.Right - 4, e.Bounds.Y);
        }

        using (var dotBrush = new SolidBrush(PureWhite))
        {
            g.FillEllipse(dotBrush, e.Bounds.X + 8, e.Bounds.Y + (e.Bounds.Height - 5) / 2, 5, 5);
        }

        string name = item.Record.DeviceName;
        string meta = $"Paired {item.Record.PairedAtUtc.ToLocalTime():MMM d, HH:mm}";

        TextRenderer.DrawText(
            g,
            name,
            _listTitleFont,
            new Rectangle(e.Bounds.X + 20, e.Bounds.Y, 225, e.Bounds.Height),
            selected ? PureWhite : TextPrimary,
            TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPadding);

        TextRenderer.DrawText(
            g,
            meta,
            _listMetaFont,
            new Rectangle(e.Bounds.Right - 144, e.Bounds.Y, 136, e.Bounds.Height),
            TextSecondary,
            TextFormatFlags.VerticalCenter | TextFormatFlags.Right | TextFormatFlags.NoPadding);
    }

    private void OnFormClosing(object? sender, FormClosingEventArgs e)
    {
        if (e.CloseReason == CloseReason.UserClosing)
        {
            e.Cancel = true;
            Hide();
        }
    }

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        if (WindowState == FormWindowState.Minimized)
        {
            Hide();
            WindowState = FormWindowState.Normal;
        }
    }

    private void UpdateActionStates()
    {
        bool hasSelection = _pairedDevicesList.SelectedIndex >= 0;
        _revokeBtn.Enabled = hasSelection;

        bool canRemoveCustom = _appsEngine is not null &&
            _customAppsList.SelectedItem is CustomAppDisplayItem customItem &&
            !customItem.IsBuiltIn;
        _removeCustomAppBtn.Enabled = canRemoveCustom;
    }

    private void BrowseCustomExecutable()
    {
        using var dialog = new OpenFileDialog
        {
            Title = "Choose Application Executable",
            Filter = "Applications (*.exe;*.lnk)|*.exe;*.lnk|Executables (*.exe)|*.exe|All files (*.*)|*.*",
            CheckFileExists = true,
            Multiselect = false
        };

        if (dialog.ShowDialog(this) != DialogResult.OK)
        {
            return;
        }

        _customAppPathInput.Text = dialog.FileName;
        if (string.IsNullOrWhiteSpace(_customAppNameInput.Text))
        {
            _customAppNameInput.Text = Path.GetFileNameWithoutExtension(dialog.FileName);
        }
    }

    private async Task AddCustomExecutableAsync()
    {
        if (_appsEngine is null)
        {
            return;
        }

        string name = _customAppNameInput.Text.Trim();
        string path = _customAppPathInput.Text.Trim().Trim('"');
        if (string.IsNullOrWhiteSpace(path))
        {
            MessageBox.Show(this, "Please select or enter a path to an .exe file.", "Add Custom App", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }

        if (string.IsNullOrWhiteSpace(name))
        {
            name = Path.GetFileNameWithoutExtension(path);
        }

        _addCustomAppBtn.Enabled = false;
        try
        {
            await _appsEngine.AddCustomAppAsync(name, path);
            _customAppNameInput.Clear();
            _customAppPathInput.Clear();
            RefreshCustomAppsList();
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, "Could Not Add Custom App", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            _addCustomAppBtn.Enabled = true;
            UpdateActionStates();
        }
    }

    private async Task RemoveSelectedCustomAppAsync()
    {
        if (_appsEngine is null ||
            _customAppsList.SelectedItem is not CustomAppDisplayItem item ||
            item.IsBuiltIn)
        {
            return;
        }

        _removeCustomAppBtn.Enabled = false;
        try
        {
            await _appsEngine.RemoveCustomAppAsync(item.Entry.ExecutablePath);
            RefreshCustomAppsList();
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, "Remove Custom App", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            UpdateActionStates();
        }
    }

    private void OnDrawCustomAppItem(object? sender, DrawItemEventArgs e)
    {
        if (e.Index < 0 || e.Index >= _customAppsList.Items.Count ||
            _customAppsList.Items[e.Index] is not CustomAppDisplayItem item)
        {
            return;
        }

        var g = e.Graphics;
        bool selected = (e.State & DrawItemState.Selected) == DrawItemState.Selected;
        using (var bgBrush = new SolidBrush(selected ? Color.FromArgb(26, 26, 26) : BgInput))
        {
            g.FillRectangle(bgBrush, e.Bounds);
        }

        if (e.Index > 0)
        {
            using var sepPen = new Pen(Hairline, 1f);
            g.DrawLine(sepPen, e.Bounds.X + 4, e.Bounds.Y, e.Bounds.Right - 4, e.Bounds.Y);
        }

        TextRenderer.DrawText(
            g,
            item.Entry.Name,
            _listTitleFont,
            new Rectangle(e.Bounds.X + 8, e.Bounds.Y, 136, e.Bounds.Height),
            selected ? PureWhite : TextPrimary,
            TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPadding);

        TextRenderer.DrawText(
            g,
            item.Entry.ExecutablePath,
            _listMetaFont,
            new Rectangle(e.Bounds.X + 150, e.Bounds.Y, Math.Max(60, e.Bounds.Width - 158), e.Bounds.Height),
            TextSecondary,
            TextFormatFlags.VerticalCenter | TextFormatFlags.PathEllipsis | TextFormatFlags.NoPadding);
    }

    private void RefreshCustomAppsList()
    {
        if (_appsEngine is null)
        {
            _customAppsCountLabel.Text = "0 added";
            _emptyCustomAppsLabel.Visible = true;
            _customAppsList.Visible = false;
            return;
        }

        var custom = _appsEngine
            .GetCustomApps()
            .Where(entry => !_appsEngine.IsBuiltInCustomApp(entry))
            .ToList();

        _customAppsCountLabel.Text = $"{custom.Count} added";
        _emptyCustomAppsLabel.Visible = custom.Count == 0;
        _customAppsList.Visible = custom.Count > 0;

        bool changed = _customAppsList.Items.Count != custom.Count ||
            !custom.Select(a => (a.Name, a.ExecutablePath)).SequenceEqual(
                _customAppsList.Items.Cast<CustomAppDisplayItem>().Select(i => (i.Entry.Name, i.Entry.ExecutablePath)));

        if (changed)
        {
            _customAppsList.Items.Clear();
            foreach (var entry in custom)
            {
                _customAppsList.Items.Add(new CustomAppDisplayItem(entry, isBuiltIn: false));
            }
        }
    }

    public void RefreshView()
    {
        var lanIps = MdnsAdvertiser.GetLocalLanIPv4Addresses();
        string primaryHost = lanIps.FirstOrDefault() ?? "127.0.0.1";
        string mdnsStatus = _server.IsMdnsAdvertising ? "mDNS" : "Direct";
        string hostName = _server.HostName;

        _serverHealthy = _server.IsRunning;
        _statusLabel.Text = _server.IsRunning
            ? $"Running · {_server.ConnectedClientCount} connected · {mdnsStatus}"
            : "Stopped";
        _statusLabel.ForeColor = _serverHealthy ? TextSecondary : TextMuted;
        _statusDot.Invalidate();

        string endpoints = lanIps.Count > 0
            ? string.Join(", ", lanIps.Select(ip => $"wss://{ip}:{_port}/ws"))
            : $"wss://127.0.0.1:{_port}/ws";
        _endpointLabel.Text = endpoints;

        string pin = _pairingService.CurrentPin;
        _pinLabel.Text = $"{pin[..3]} {pin[3..]}";

        var remaining = _pairingService.PinExpiresAtUtc - DateTimeOffset.UtcNow;
        int sec = Math.Max(0, (int)Math.Ceiling(remaining.TotalSeconds));
        _pinExpiryLabel.Text = $"Expires in {sec / 60:D2}:{sec % 60:D2}";

        _qrDeviceNameLabel.Text = hostName;

        string qrPayload =
            $"deskdock://pair?host={Uri.EscapeDataString(primaryHost)}&port={_port}" +
            $"&fp={Uri.EscapeDataString(_pairingService.CertificateFingerprintSha256)}" +
            $"&pin={Uri.EscapeDataString(pin)}&name={Uri.EscapeDataString(hostName)}";

        if (!string.Equals(qrPayload, _lastQrPayload, StringComparison.Ordinal))
        {
            _lastQrPayload = qrPayload;
            UpdateQrImage(qrPayload);
        }

        var devices = _pairingService.GetPairedDevices();
        _pairedCountLabel.Text = $"{devices.Count} connected";
        _emptyDevicesLabel.Visible = devices.Count == 0;
        _pairedDevicesList.Visible = devices.Count > 0;

        if (_pairedDevicesList.Items.Count != devices.Count ||
            !devices.Select(d => d.DeviceId).SequenceEqual(
                _pairedDevicesList.Items.Cast<PairedDeviceDisplayItem>().Select(i => i.Record.DeviceId)))
        {
            _pairedDevicesList.Items.Clear();
            foreach (var d in devices)
            {
                _pairedDevicesList.Items.Add(new PairedDeviceDisplayItem(d));
            }
            if (_pairedDevicesList.Items.Count > 0 && _pairedDevicesList.SelectedIndex < 0)
            {
                _pairedDevicesList.SelectedIndex = 0;
            }
        }

        RefreshCustomAppsList();
        UpdateActionStates();
    }

    private void UpdateQrImage(string payload)
    {
        using var generator = new QRCodeGenerator();
        using var data = generator.CreateQrCode(payload, QRCodeGenerator.ECCLevel.M);
        using var qr = new PngByteQRCode(data);
        byte[] png = qr.GetGraphic(8);
        using var ms = new MemoryStream(png);
        var oldImage = _qrPictureBox.Image;
        _qrPictureBox.Image = Image.FromStream(ms);
        oldImage?.Dispose();
    }

    private void PromptAddFirewallRule()
    {
        var result = MessageBox.Show(
            this,
            $"Allow inbound TCP port {_port} on Private Wi-Fi networks so your phone can reach DeskDock?\n\nThis will prompt Windows UAC to add a Private-profile firewall rule.",
            "Windows Firewall",
            MessageBoxButtons.YesNo,
            MessageBoxIcon.Question);

        if (result != DialogResult.Yes)
        {
            return;
        }

        try
        {
            var psi = new ProcessStartInfo("netsh.exe")
            {
                Arguments = $"advfirewall firewall add rule name=\"DeskDock Agent\" dir=in action=allow protocol=TCP localport={_port} profile=private",
                UseShellExecute = true,
                Verb = "runas",
                WindowStyle = ProcessWindowStyle.Hidden
            };
            using var proc = Process.Start(psi);
            proc?.WaitForExit(10000);
            MessageBox.Show(this, "Windows Firewall rule added for Private networks.", "Windows Firewall", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, $"Could not configure Windows Firewall automatically: {ex.Message}", "Windows Firewall", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _savedFeedbackTimer.Stop();
            _savedFeedbackTimer.Dispose();
            _refreshTimer.Stop();
            _refreshTimer.Dispose();
            _qrPictureBox.Image?.Dispose();
            _headerLogoBitmap?.Dispose();
            _listTitleFont.Dispose();
            _listMetaFont.Dispose();
        }

        base.Dispose(disposing);
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    private sealed class SharpInputFrame : Panel
    {
        [DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
        public Color BorderColor { get; set; } = BorderInput;

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            using var brush = new SolidBrush(BackColor);
            e.Graphics.FillRectangle(brush, ClientRectangle);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            using var pen = new Pen(BorderColor, 1f);
            e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
        }
    }

    private sealed class FlatButton : Control
    {
        private bool _hovered;
        private bool _pressed;

        [DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
        public Color FillColor { get; set; } = BgButton;

        [DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
        public Color HoverColor { get; set; } = BgButtonHover;

        [DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
        public Color BorderColor { get; set; } = BorderInput;

        public FlatButton()
        {
            DoubleBuffered = true;
            Cursor = Cursors.Hand;
            SetStyle(
                ControlStyles.UserPaint |
                ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer,
                true);
        }

        protected override void OnMouseEnter(EventArgs e)
        {
            _hovered = true;
            Invalidate();
            base.OnMouseEnter(e);
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            _hovered = false;
            _pressed = false;
            Invalidate();
            base.OnMouseLeave(e);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left && Enabled)
            {
                _pressed = true;
                Invalidate();
            }
            base.OnMouseDown(e);
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            _pressed = false;
            Invalidate();
            base.OnMouseUp(e);
        }

        protected override void OnEnabledChanged(EventArgs e)
        {
            Cursor = Enabled ? Cursors.Hand : Cursors.Default;
            Invalidate();
            base.OnEnabledChanged(e);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Color bg = !Enabled
                ? BgChrome
                : (_pressed
                    ? Color.FromArgb(
                        Math.Max(0, FillColor.R - 18),
                        Math.Max(0, FillColor.G - 18),
                        Math.Max(0, FillColor.B - 18))
                    : (_hovered ? HoverColor : FillColor));

            using (var brush = new SolidBrush(bg))
            {
                e.Graphics.FillRectangle(brush, ClientRectangle);
            }

            using (var pen = new Pen(Enabled ? BorderColor : Hairline, 1f))
            {
                e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
            }

            TextRenderer.DrawText(
                e.Graphics,
                Text,
                Font,
                ClientRectangle,
                Enabled ? ForeColor : TextMuted,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
        }
    }

    private sealed class MinimalCheckControl : Control
    {
        private bool _checked;
        private bool _hovered;

        public event EventHandler? CheckedChanged;

        [DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
        public bool Checked
        {
            get => _checked;
            set
            {
                if (_checked == value)
                {
                    return;
                }

                _checked = value;
                Invalidate();
                CheckedChanged?.Invoke(this, EventArgs.Empty);
            }
        }

        public MinimalCheckControl()
        {
            DoubleBuffered = true;
            Cursor = Cursors.Hand;
            SetStyle(
                ControlStyles.UserPaint |
                ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer,
                true);
        }

        protected override void OnMouseEnter(EventArgs e)
        {
            _hovered = true;
            Invalidate();
            base.OnMouseEnter(e);
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            _hovered = false;
            Invalidate();
            base.OnMouseLeave(e);
        }

        protected override void OnClick(EventArgs e)
        {
            Checked = !Checked;
            base.OnClick(e);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using (var bgBrush = new SolidBrush(_checked ? PureWhite : BgInput))
            {
                e.Graphics.FillRectangle(bgBrush, ClientRectangle);
            }

            using (var borderPen = new Pen(_checked ? PureWhite : (_hovered ? TextSecondary : BorderInput), 1f))
            {
                e.Graphics.DrawRectangle(borderPen, 0, 0, Width - 1, Height - 1);
            }

            if (_checked)
            {
                using var checkPen = new Pen(Color.Black, 1.8f);
                e.Graphics.DrawLines(checkPen,
                [
                    new Point(3, 8),
                    new Point(6, 11),
                    new Point(12, 4)
                ]);
            }
        }
    }

    private sealed class PairedDeviceDisplayItem(PairedDeviceRecord record)
    {
        public PairedDeviceRecord Record { get; } = record;
        public override string ToString() => $"{Record.DeviceName}  (paired {Record.PairedAtUtc.ToLocalTime():MMM d, HH:mm})";
    }

    private sealed class CustomAppDisplayItem(CustomAppEntry entry, bool isBuiltIn)
    {
        public CustomAppEntry Entry { get; } = entry;
        public bool IsBuiltIn { get; } = isBuiltIn;
        public override string ToString() => $"{Entry.Name} -> {Entry.ExecutablePath}";
    }
}
