using System.Diagnostics;
using System.Runtime.InteropServices;

namespace DeskDock.Core.Input;

/// <summary>
/// Controls the Windows 11 pointer and scroll wheel using Win32 SendInput with
/// high-frequency sub-frame pacing (~350 Hz) and sub-pixel remainder accumulation.
/// </summary>
public sealed class WindowsTrackpadEngine : ITrackpadEngine, IDisposable
{
    private const uint InputMouse = 0;
    private const uint InputKeyboard = 1;

    private const uint KeyEventKeyUp = 0x0002;
    private const uint KeyEventUnicode = 0x0004;

    private const ushort VkBack = 0x08;
    private const ushort VkTab = 0x09;
    private const ushort VkReturn = 0x0D;
    private const ushort VkEscape = 0x1B;
    private const ushort VkDelete = 0x2E;

    private const uint MouseEventMove = 0x0001;
    private const uint MouseEventLeftDown = 0x0002;
    private const uint MouseEventLeftUp = 0x0004;
    private const uint MouseEventRightDown = 0x0008;
    private const uint MouseEventRightUp = 0x0010;
    private const uint MouseEventMiddleDown = 0x0020;
    private const uint MouseEventMiddleUp = 0x0040;
    private const uint MouseEventWheel = 0x0800;
    private const uint MouseEventHWheel = 0x1000;

    private const uint CreateWaitableTimerHighResolution = 0x00000002;
    private const uint TimerAllAccess = 0x001F0003;
    private const uint DesktopReadObjects = 0x0001;
    private const uint DesktopWriteObjects = 0x0002;
    private const uint DesktopSwitchDesktop = 0x0100;
    private const uint InputDesktopAccess = DesktopReadObjects | DesktopWriteObjects | DesktopSwitchDesktop;
    private const int ErrorAccessDenied = 5;
    private const long PacerInterval100Ns = -28_000L; // ~2.8 ms (~350 Hz)

    [Flags]
    private enum MouseButtonsMask : byte
    {
        None = 0,
        Left = 1,
        Right = 2,
        Middle = 4
    }

    private readonly object _sync = new();
    private readonly object _sendSync = new();
    private readonly Func<INPUT[], (uint Sent, int Win32Error)> _sendInputs;
    private readonly Func<Func<(uint Sent, int Win32Error)>, (uint Sent, int Win32Error)> _runOnInputDesktop;
    private readonly bool _enablePacer;
    private readonly AutoResetEvent? _wakeSignal;
    private readonly Thread? _pacerThread;

    private double _queuedX;
    private double _queuedY;
    private double _subPixelX;
    private double _subPixelY;
    private double _remScrollX;
    private double _remScrollY;
    private long _lastMotionTimestamp;
    private long _lastBlockedStreamNoticeTimestamp;
    private int _consecutiveBlockedStreamInputs;
    private MouseButtonsMask _pressedButtonsMask;
    private MouseButtonsMask _pendingReleaseMask;
    private bool _pacerAlive;
    private int _disposed;

    public WindowsTrackpadEngine()
        : this((Func<INPUT[], (uint Sent, int Win32Error)>?)null, null, enablePacer: true)
    {
    }

    internal WindowsTrackpadEngine(Action<INPUT[]>? sendInputsOverride, bool enablePacer = true)
        : this(
            sendInputsOverride is null
                ? null
                : inputs =>
                {
                    sendInputsOverride(inputs);
                    return ((uint)inputs.Length, 0);
                },
            null,
            enablePacer)
    {
    }

    internal WindowsTrackpadEngine(
        Func<INPUT[], (uint Sent, int Win32Error)>? sendInputsOverride,
        Func<Func<(uint Sent, int Win32Error)>, (uint Sent, int Win32Error)>? runOnInputDesktopOverride = null,
        bool enablePacer = true)
    {
        _sendInputs = sendInputsOverride ?? SendMouseInputsNativeCore;
        _runOnInputDesktop = runOnInputDesktopOverride ?? RunOnCleanInputDesktopThread;
        _enablePacer = enablePacer;

        if (_enablePacer)
        {
            _wakeSignal = new AutoResetEvent(false);
            _pacerAlive = true;
            _pacerThread = new Thread(RunPacerLoop)
            {
                IsBackground = true,
                Name = "DeskDock-TrackpadPacer",
                Priority = ThreadPriority.AboveNormal
            };
            _pacerThread.Start();
        }
    }

    public void MoveRelative(double dx, double dy)
    {
        if (!double.IsFinite(dx) || !double.IsFinite(dy))
        {
            throw new ArgumentException("Movement deltas must be finite numbers.");
        }

        double clampedX = Math.Clamp(dx, -2000.0, 2000.0);
        double clampedY = Math.Clamp(dy, -2000.0, 2000.0);

        int intDx = 0;
        int intDy = 0;
        bool wakePacer = false;

        lock (_sync)
        {
            _queuedX += clampedX;
            _queuedY += clampedY;
            _lastMotionTimestamp = Stopwatch.GetTimestamp();

            bool shouldPace = _enablePacer &&
                              Volatile.Read(ref _pacerAlive) &&
                              Volatile.Read(ref _disposed) == 0 &&
                              (Math.Abs(_queuedX) >= 0.9 || Math.Abs(_queuedY) >= 0.9);
            if (shouldPace)
            {
                // Emit an immediate leading fraction for 0 ms responsiveness, then glide the rest across ~8 ms.
                TransferFractionToSubPixelUnsafe(0.38, out intDx, out intDy);
                wakePacer = Math.Abs(_queuedX) > 1e-6 || Math.Abs(_queuedY) > 1e-6;
            }
            else
            {
                FlushQueuedToSubPixelUnsafe(out intDx, out intDy);
            }
        }

        if (wakePacer)
        {
            SignalPacerSafe();
        }

        EmitMoveDelta(intDx, intDy);
    }

    public void SendButton(string button, string action)
    {
        if (string.IsNullOrWhiteSpace(button) || string.IsNullOrWhiteSpace(action))
        {
            throw new ArgumentException("Both 'button' and 'action' are required.");
        }

        // Land the pointer at its exact queued stopping position before clicking.
        FlushPendingMove();

        // Release any stale window capture left behind by closing or minimized windows
        // so that clicking always reaches the desktop/window under the cursor.
        if (_sendInputs == SendMouseInputsNativeCore)
        {
            try
            {
                nint captureHwnd = NativeMethods.GetCapture();
                if (captureHwnd != nint.Zero && (!NativeMethods.IsWindow(captureHwnd) || !NativeMethods.IsWindowVisible(captureHwnd) || NativeMethods.IsIconic(captureHwnd)))
                {
                    NativeMethods.ReleaseCapture();
                }
            }
            catch { }
        }

        uint downFlag;
        uint upFlag;
        switch (button.Trim().ToLowerInvariant())
        {
            case "left":
                downFlag = MouseEventLeftDown;
                upFlag = MouseEventLeftUp;
                break;
            case "right":
                downFlag = MouseEventRightDown;
                upFlag = MouseEventRightUp;
                break;
            case "middle":
                downFlag = MouseEventMiddleDown;
                upFlag = MouseEventMiddleUp;
                break;
            default:
                throw new ArgumentException($"Unsupported button '{button}'.");
        }

        bool throwOnBlocked = _sendInputs != SendMouseInputsNativeCore;
        switch (action.Trim().ToLowerInvariant())
        {
            case "down":
                SendMouseInputs([CreateMouseInput(0, 0, 0, downFlag)], throwOnBlocked: throwOnBlocked);
                if (_sendInputs == SendMouseInputsNativeCore)
                {
                    NativeMethods.mouse_event(downFlag, 0, 0, 0, nint.Zero);
                }
                break;
            case "up":
                SendMouseInputs([CreateMouseInput(0, 0, 0, upFlag)], throwOnBlocked: throwOnBlocked);
                if (_sendInputs == SendMouseInputsNativeCore)
                {
                    NativeMethods.mouse_event(upFlag, 0, 0, 0, nint.Zero);
                }
                break;
            case "click":
                if (_sendInputs == SendMouseInputsNativeCore)
                {
                    SendMouseInputs([CreateMouseInput(0, 0, 0, downFlag)], throwOnBlocked: false);
                    NativeMethods.mouse_event(downFlag, 0, 0, 0, nint.Zero);
                    Thread.Sleep(15);
                    SendMouseInputs([CreateMouseInput(0, 0, 0, upFlag)], throwOnBlocked: false);
                    NativeMethods.mouse_event(upFlag, 0, 0, 0, nint.Zero);
                }
                else
                {
                    SendMouseInputs(
                    [
                        CreateMouseInput(0, 0, 0, downFlag),
                        CreateMouseInput(0, 0, 0, upFlag)
                    ], throwOnBlocked: throwOnBlocked);
                }
                break;
            case "double":
                if (_sendInputs == SendMouseInputsNativeCore)
                {
                    SendMouseInputs([CreateMouseInput(0, 0, 0, downFlag)], throwOnBlocked: false);
                    NativeMethods.mouse_event(downFlag, 0, 0, 0, nint.Zero);
                    Thread.Sleep(15);
                    SendMouseInputs([CreateMouseInput(0, 0, 0, upFlag)], throwOnBlocked: false);
                    NativeMethods.mouse_event(upFlag, 0, 0, 0, nint.Zero);
                    Thread.Sleep(40);
                    SendMouseInputs([CreateMouseInput(0, 0, 0, downFlag)], throwOnBlocked: false);
                    NativeMethods.mouse_event(downFlag, 0, 0, 0, nint.Zero);
                    Thread.Sleep(15);
                    SendMouseInputs([CreateMouseInput(0, 0, 0, upFlag)], throwOnBlocked: false);
                    NativeMethods.mouse_event(upFlag, 0, 0, 0, nint.Zero);
                }
                else
                {
                    SendMouseInputs(
                    [
                        CreateMouseInput(0, 0, 0, downFlag),
                        CreateMouseInput(0, 0, 0, upFlag),
                        CreateMouseInput(0, 0, 0, downFlag),
                        CreateMouseInput(0, 0, 0, upFlag)
                    ], throwOnBlocked: throwOnBlocked);
                }
                break;
            default:
                throw new ArgumentException($"Unsupported button action '{action}'.");
        }
    }

    public void Scroll(double dx, double dy)
    {
        if (!double.IsFinite(dx) || !double.IsFinite(dy))
        {
            throw new ArgumentException("Scroll deltas must be finite numbers.");
        }

        double clampedX = Math.Clamp(dx, -2400.0, 2400.0);
        double clampedY = Math.Clamp(dy, -2400.0, 2400.0);

        int intWheelX;
        int intWheelY;
        lock (_sync)
        {
            _remScrollX += clampedX;
            _remScrollY += clampedY;
            intWheelX = (int)Math.Truncate(_remScrollX);
            intWheelY = (int)Math.Truncate(_remScrollY);
            _remScrollX -= intWheelX;
            _remScrollY -= intWheelY;
        }

        if (intWheelX == 0 && intWheelY == 0)
        {
            return;
        }

        if (intWheelY != 0 && intWheelX != 0)
        {
            SendMouseInputs(
            [
                CreateMouseInput(0, 0, unchecked((uint)intWheelY), MouseEventWheel),
                CreateMouseInput(0, 0, unchecked((uint)intWheelX), MouseEventHWheel)
            ],
            throwOnBlocked: false);
        }
        else if (intWheelY != 0)
        {
            SendMouseInputs(
                [CreateMouseInput(0, 0, unchecked((uint)intWheelY), MouseEventWheel)],
                throwOnBlocked: false);
        }
        else
        {
            SendMouseInputs(
                [CreateMouseInput(0, 0, unchecked((uint)intWheelX), MouseEventHWheel)],
                throwOnBlocked: false);
        }
    }

    public void TypeText(string text)
    {
        ArgumentNullException.ThrowIfNull(text);
        if (text.Length == 0)
        {
            return;
        }

        string normalized = text.Length > 16384 ? text[..16384] : text;
        var batch = new List<INPUT>(Math.Min(normalized.Length * 2, 512));

        void FlushBatch()
        {
            if (batch.Count == 0) return;
            SendMouseInputs(batch.ToArray());
            batch.Clear();
        }

        for (int i = 0; i < normalized.Length; i++)
        {
            char ch = normalized[i];
            if (ch == '\r')
            {
                if (i + 1 < normalized.Length && normalized[i + 1] == '\n')
                {
                    i++;
                }

                AddVirtualKeyPress(batch, VkReturn);
            }
            else if (ch == '\n')
            {
                AddVirtualKeyPress(batch, VkReturn);
            }
            else if (ch == '\t')
            {
                AddVirtualKeyPress(batch, VkTab);
            }
            else
            {
                batch.Add(CreateKeyboardInput(0, ch, KeyEventUnicode));
                batch.Add(CreateKeyboardInput(0, ch, KeyEventUnicode | KeyEventKeyUp));
            }

            if (batch.Count >= 512)
            {
                FlushBatch();
            }
        }

        FlushBatch();
    }

    public void SendKey(string key, int count = 1)
    {
        if (string.IsNullOrWhiteSpace(key))
        {
            throw new ArgumentException("Key name is required.", nameof(key));
        }

        ushort vk = key.Trim().ToLowerInvariant() switch
        {
            "backspace" => VkBack,
            "enter" or "return" => VkReturn,
            "tab" => VkTab,
            "escape" or "esc" => VkEscape,
            "delete" or "del" => VkDelete,
            _ => throw new ArgumentException($"Unsupported key '{key}'.")
        };

        int repeat = Math.Clamp(count, 1, 128);
        var inputs = new List<INPUT>(repeat * 2);
        for (int i = 0; i < repeat; i++)
        {
            AddVirtualKeyPress(inputs, vk);
        }

        SendMouseInputs(inputs.ToArray());
    }

    private static void AddVirtualKeyPress(List<INPUT> inputs, ushort virtualKey)
    {
        inputs.Add(CreateKeyboardInput(virtualKey, 0, 0));
        inputs.Add(CreateKeyboardInput(virtualKey, 0, KeyEventKeyUp));
    }

    internal void FlushPendingMove()
    {
        int intDx;
        int intDy;
        lock (_sync)
        {
            FlushQueuedToSubPixelUnsafe(out intDx, out intDy);
        }

        EmitMoveDelta(intDx, intDy);
    }

    private void RunPacerLoop()
    {
        IntPtr waitTimer = CreateHighResTimer();
        try
        {
            while (Volatile.Read(ref _disposed) == 0)
            {
                _wakeSignal!.WaitOne();
                if (Volatile.Read(ref _disposed) != 0)
                {
                    break;
                }

                long lastTick = Stopwatch.GetTimestamp();
                while (Volatile.Read(ref _disposed) == 0)
                {
                    WaitTimerInterval(waitTimer, PacerInterval100Ns);
                    if (Volatile.Read(ref _disposed) != 0)
                    {
                        break;
                    }

                    long now = Stopwatch.GetTimestamp();
                    double elapsedMs = (now - lastTick) * 1000.0 / Stopwatch.Frequency;
                    lastTick = now;

                    int intDx = 0;
                    int intDy = 0;
                    bool keepGoing;

                    lock (_sync)
                    {
                        if (Math.Abs(_queuedX) < 1e-6 && Math.Abs(_queuedY) < 1e-6)
                        {
                            _queuedX = 0;
                            _queuedY = 0;
                            break;
                        }

                        double msSinceInput = (now - _lastMotionTimestamp) * 1000.0 / Stopwatch.Frequency;
                        if (Math.Abs(_queuedX) < 0.35 && Math.Abs(_queuedY) < 0.35 && msSinceInput >= 10.0)
                        {
                            FlushQueuedToSubPixelUnsafe(out intDx, out intDy);
                            keepGoing = false;
                        }
                        else
                        {
                            double alpha = 1.0 - Math.Exp(-Math.Clamp(elapsedMs, 0.5, 16.0) / 6.0);
                            TransferFractionToSubPixelUnsafe(alpha, out intDx, out intDy);
                            keepGoing = Math.Abs(_queuedX) >= 1e-6 || Math.Abs(_queuedY) >= 1e-6;
                        }
                    }

                    try
                    {
                        EmitMoveDelta(intDx, intDy, fromPacer: true);
                    }
                    catch
                    {
                        // Never allow transient or UIPI input failures to terminate the pacer thread.
                    }

                    if (!keepGoing)
                    {
                        break;
                    }
                }
            }
        }
        finally
        {
            Volatile.Write(ref _pacerAlive, false);
            if (waitTimer != IntPtr.Zero)
            {
                NativeMethods.CloseHandle(waitTimer);
            }
        }
    }

    private void TransferFractionToSubPixelUnsafe(double fraction, out int intDx, out int intDy)
    {
        double clampedFrac = Math.Clamp(fraction, 0.0, 1.0);
        double stepX = _queuedX * clampedFrac;
        double stepY = _queuedY * clampedFrac;
        _queuedX -= stepX;
        _queuedY -= stepY;

        _subPixelX += stepX;
        _subPixelY += stepY;
        intDx = ExtractWholePixels(ref _subPixelX);
        intDy = ExtractWholePixels(ref _subPixelY);
    }

    private void FlushQueuedToSubPixelUnsafe(out int intDx, out int intDy)
    {
        _subPixelX += _queuedX;
        _subPixelY += _queuedY;
        _queuedX = 0;
        _queuedY = 0;

        intDx = ExtractWholePixels(ref _subPixelX);
        intDy = ExtractWholePixels(ref _subPixelY);
    }

    private static int ExtractWholePixels(ref double subPixel)
    {
        double nearest = Math.Round(subPixel);
        if (Math.Abs(subPixel - nearest) < 1e-9)
        {
            subPixel = 0;
            return (int)nearest;
        }

        int truncated = (int)Math.Truncate(subPixel);
        subPixel -= truncated;
        return truncated;
    }

    private void EmitMoveDelta(int intDx, int intDy, bool fromPacer = false)
    {
        if (intDx == 0 && intDy == 0)
        {
            return;
        }

        if (_sendInputs == SendMouseInputsNativeCore)
        {
            NativeMethods.POINT before = default;
            bool gotPos = NativeMethods.GetCursorPos(out before);

            SendMouseInputs(
                [CreateMouseInput(intDx, intDy, 0, MouseEventMove)],
                throwOnBlocked: false,
                allowStreamNotice: false);

            if (gotPos && NativeMethods.GetCursorPos(out NativeMethods.POINT after))
            {
                // If SendInput was dropped or rejected (e.g. desktop focus transition or no active window),
                // update hardware cursor directly via SetCursorPos so the cursor never freezes on desktop.
                bool movedX = intDx == 0 || after.X != before.X;
                bool movedY = intDy == 0 || after.Y != before.Y;
                if (!movedX || !movedY)
                {
                    NativeMethods.SetCursorPos(before.X + intDx, before.Y + intDy);
                }
            }

            // Release any stale capture left behind by closing or minimized windows
            if (_pressedButtonsMask == MouseButtonsMask.None)
            {
                nint captureHwnd = NativeMethods.GetCapture();
                if (captureHwnd != nint.Zero && (!NativeMethods.IsWindow(captureHwnd) || !NativeMethods.IsWindowVisible(captureHwnd)))
                {
                    NativeMethods.ReleaseCapture();
                }
            }
        }
        else
        {
            SendMouseInputs(
                [CreateMouseInput(intDx, intDy, 0, MouseEventMove)],
                throwOnBlocked: false,
                allowStreamNotice: false);
        }
    }

    private void SignalPacerSafe()
    {
        try
        {
            _wakeSignal?.Set();
        }
        catch (ObjectDisposedException)
        {
        }
    }

    private static IntPtr CreateHighResTimer()
    {
        try
        {
            IntPtr h = NativeMethods.CreateWaitableTimerExW(
                IntPtr.Zero,
                null,
                CreateWaitableTimerHighResolution,
                TimerAllAccess);
            if (h != IntPtr.Zero)
            {
                return h;
            }

            return NativeMethods.CreateWaitableTimerExW(IntPtr.Zero, null, 0, TimerAllAccess);
        }
        catch
        {
            return IntPtr.Zero;
        }
    }

    private static void WaitTimerInterval(IntPtr timer, long relative100Ns)
    {
        if (timer != IntPtr.Zero &&
            NativeMethods.SetWaitableTimer(timer, ref relative100Ns, 0, IntPtr.Zero, IntPtr.Zero, false))
        {
            _ = NativeMethods.WaitForSingleObject(timer, 20);
            return;
        }

        Thread.Sleep(2);
    }

    private static INPUT CreateKeyboardInput(ushort virtualKey, ushort scanCode, uint flags) =>
        new()
        {
            Type = InputKeyboard,
            Union = new InputUnion
            {
                Keyboard = new KEYBDINPUT
                {
                    WVk = virtualKey,
                    WScan = scanCode,
                    DwFlags = flags,
                    Time = 0,
                    DwExtraInfo = nint.Zero
                }
            }
        };

    private static INPUT CreateMouseInput(int dx, int dy, uint mouseData, uint flags) =>
        new()
        {
            Type = InputMouse,
            Union = new InputUnion
            {
                Mouse = new MOUSEINPUT
                {
                    Dx = dx,
                    Dy = dy,
                    MouseData = mouseData,
                    DwFlags = flags,
                    Time = 0,
                    DwExtraInfo = nint.Zero
                }
            }
        };

    private void SendMouseInputs(INPUT[] inputs, bool throwOnBlocked = true, bool allowStreamNotice = true)
    {
        if (inputs.Length == 0)
        {
            return;
        }

        int lastError = 0;
        bool allSent;

        lock (_sendSync)
        {
            allSent = TryDispatchBatchLocked(inputs, out lastError);
            if (!allSent)
            {
                // In production with native OS SendInput, try immediate mouse_event / keybd_event fallback
                // without waiting or blocking when desktop focus changes (minimizing, closing apps, desktop shell).
                if (TryFallbackDispatchLocked(inputs))
                {
                    _consecutiveBlockedStreamInputs = 0;
                    FlushPendingButtonReleasesLocked(inputs);
                    return;
                }

                // Re-bind to the active input desktop and retry the unsent suffix once.
                var remainingSlice = _lastUnsentSlice ?? inputs;
                var retryResult = _runOnInputDesktop(() => _sendInputs(remainingSlice));
                if (retryResult.Sent >= remainingSlice.Length)
                {
                    RecordSentButtonsLocked(remainingSlice);
                    allSent = true;
                    lastError = 0;
                }
                else
                {
                    if (retryResult.Sent > 0)
                    {
                        RecordSentButtonsLocked(remainingSlice.AsSpan(0, (int)retryResult.Sent));
                    }
                    lastError = retryResult.Win32Error != 0 ? retryResult.Win32Error : lastError;
                }
            }

            if (allSent)
            {
                _consecutiveBlockedStreamInputs = 0;
                FlushPendingButtonReleasesLocked(inputs);
                return;
            }

            // Fallback for background/minimized execution when SendInput is blocked by foreground window privileges
            if (TryFallbackDispatchLocked(inputs))
            {
                _consecutiveBlockedStreamInputs = 0;
                FlushPendingButtonReleasesLocked(inputs);
                return;
            }

            RecordFailedButtonReleasesLocked(inputs);
        }

        if (throwOnBlocked)
        {
            throw CreateInputBlockedException(lastError);
        }
    }

    private INPUT[]? _lastUnsentSlice;

    private bool TryFallbackDispatchLocked(INPUT[] inputs)
    {
        // Only use native mouse_event / keybd_event fallback when using real OS SendInput (not test mock)
        if (_sendInputs != SendMouseInputsNativeCore)
        {
            return false;
        }

        var slice = _lastUnsentSlice ?? inputs;
        if (slice.Length == 0) return true;

        try
        {
            nint captureHwnd = NativeMethods.GetCapture();
            if (captureHwnd != nint.Zero && (!NativeMethods.IsWindow(captureHwnd) || !NativeMethods.IsWindowVisible(captureHwnd) || NativeMethods.IsIconic(captureHwnd)))
            {
                NativeMethods.ReleaseCapture();
            }
        }
        catch
        {
        }

        try
        {
            for (int i = 0; i < slice.Length; i++)
            {
                var input = slice[i];
                if (input.Type == InputMouse)
                {
                    var m = input.Union.Mouse;
                    NativeMethods.mouse_event(m.DwFlags, m.Dx, m.Dy, m.MouseData, m.DwExtraInfo);
                }
                else if (input.Type == InputKeyboard)
                {
                    var k = input.Union.Keyboard;
                    NativeMethods.keybd_event((byte)k.WVk, (byte)k.WScan, k.DwFlags, k.DwExtraInfo);
                }
            }

            RecordSentButtonsLocked(slice);
            return true;
        }
        catch
        {
            return false;
        }
    }

    private bool TryDispatchBatchLocked(INPUT[] inputs, out int lastError)
    {
        _lastUnsentSlice = null;
        var result = _sendInputs(inputs);
        if (result.Sent >= inputs.Length)
        {
            RecordSentButtonsLocked(inputs);
            lastError = 0;
            return true;
        }

        if (result.Sent > 0 && result.Sent < inputs.Length)
        {
            RecordSentButtonsLocked(inputs.AsSpan(0, (int)result.Sent));
            _lastUnsentSlice = inputs[(int)result.Sent..];
        }
        else
        {
            _lastUnsentSlice = inputs;
        }

        lastError = result.Win32Error;
        return false;
    }

    private void RecordSentButtonsLocked(ReadOnlySpan<INPUT> inputs)
    {
        foreach (ref readonly var input in inputs)
        {
            if (input.Type != InputMouse)
            {
                continue;
            }

            uint flags = input.Union.Mouse.DwFlags;
            if ((flags & MouseEventLeftDown) != 0) _pressedButtonsMask |= MouseButtonsMask.Left;
            if ((flags & MouseEventLeftUp) != 0)
            {
                _pressedButtonsMask &= ~MouseButtonsMask.Left;
                _pendingReleaseMask &= ~MouseButtonsMask.Left;
            }

            if ((flags & MouseEventRightDown) != 0) _pressedButtonsMask |= MouseButtonsMask.Right;
            if ((flags & MouseEventRightUp) != 0)
            {
                _pressedButtonsMask &= ~MouseButtonsMask.Right;
                _pendingReleaseMask &= ~MouseButtonsMask.Right;
            }

            if ((flags & MouseEventMiddleDown) != 0) _pressedButtonsMask |= MouseButtonsMask.Middle;
            if ((flags & MouseEventMiddleUp) != 0)
            {
                _pressedButtonsMask &= ~MouseButtonsMask.Middle;
                _pendingReleaseMask &= ~MouseButtonsMask.Middle;
            }
        }
    }

    private void RecordFailedButtonReleasesLocked(ReadOnlySpan<INPUT> inputs)
    {
        foreach (ref readonly var input in inputs)
        {
            if (input.Type != InputMouse)
            {
                continue;
            }

            uint flags = input.Union.Mouse.DwFlags;
            if ((flags & MouseEventLeftUp) != 0 && (_pressedButtonsMask & MouseButtonsMask.Left) != 0)
            {
                _pendingReleaseMask |= MouseButtonsMask.Left;
            }
            if ((flags & MouseEventRightUp) != 0 && (_pressedButtonsMask & MouseButtonsMask.Right) != 0)
            {
                _pendingReleaseMask |= MouseButtonsMask.Right;
            }
            if ((flags & MouseEventMiddleUp) != 0 && (_pressedButtonsMask & MouseButtonsMask.Middle) != 0)
            {
                _pendingReleaseMask |= MouseButtonsMask.Middle;
            }
        }
    }

    private void FlushPendingButtonReleasesLocked(ReadOnlySpan<INPUT> justSent)
    {
        MouseButtonsMask pending = _pendingReleaseMask;
        if (pending == MouseButtonsMask.None)
        {
            return;
        }

        // Do not release a button the caller just intentionally pressed down in this exact batch.
        foreach (ref readonly var input in justSent)
        {
            if (input.Type != InputMouse) continue;
            uint flags = input.Union.Mouse.DwFlags;
            if ((flags & MouseEventLeftDown) != 0) pending &= ~MouseButtonsMask.Left;
            if ((flags & MouseEventRightDown) != 0) pending &= ~MouseButtonsMask.Right;
            if ((flags & MouseEventMiddleDown) != 0) pending &= ~MouseButtonsMask.Middle;
        }

        if (pending == MouseButtonsMask.None)
        {
            return;
        }

        var releaseInputs = new List<INPUT>(3);
        if ((pending & MouseButtonsMask.Left) != 0) releaseInputs.Add(CreateMouseInput(0, 0, 0, MouseEventLeftUp));
        if ((pending & MouseButtonsMask.Right) != 0) releaseInputs.Add(CreateMouseInput(0, 0, 0, MouseEventRightUp));
        if ((pending & MouseButtonsMask.Middle) != 0) releaseInputs.Add(CreateMouseInput(0, 0, 0, MouseEventMiddleUp));

        var arr = releaseInputs.ToArray();
        var res = _sendInputs(arr);
        if (res.Sent > 0)
        {
            RecordSentButtonsLocked(arr.AsSpan(0, (int)Math.Min(res.Sent, (uint)arr.Length)));
        }
    }

    private bool ShouldSurfaceStreamBlockedError()
    {
        int count = Interlocked.Increment(ref _consecutiveBlockedStreamInputs);
        if (count < 4)
        {
            return false;
        }

        long now = Stopwatch.GetTimestamp();
        long last = Interlocked.Read(ref _lastBlockedStreamNoticeTimestamp);
        if (last != 0 && (now - last) < Stopwatch.Frequency * 12)
        {
            return false;
        }

        Interlocked.Exchange(ref _lastBlockedStreamNoticeTimestamp, now);
        return true;
    }

    private static InvalidOperationException CreateInputBlockedException(int win32Error)
    {
        string detail = win32Error == ErrorAccessDenied
            ? "Windows blocked trackpad input (an elevated Administrator window, UAC prompt, or lock screen may be active)."
            : win32Error != 0
                ? $"Windows rejected trackpad input (Win32 error {win32Error})."
                : "Windows did not accept trackpad input on the active desktop.";
        return new InvalidOperationException(detail);
    }

    private static (uint Sent, int Win32Error) SendMouseInputsNativeCore(INPUT[] inputs)
    {
        uint sent = NativeMethods.SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<INPUT>());
        int err = sent < inputs.Length ? Marshal.GetLastWin32Error() : 0;
        return (sent, err);
    }

    private static (uint Sent, int Win32Error) RunOnCleanInputDesktopThread(Func<(uint Sent, int Win32Error)> action)
    {
        IntPtr inputDesktop = NativeMethods.OpenInputDesktop(0, false, InputDesktopAccess);
        if (inputDesktop == IntPtr.Zero)
        {
            int openErr = Marshal.GetLastWin32Error();
            return (0, openErr);
        }

        IntPtr originalDesktop = NativeMethods.GetThreadDesktop(NativeMethods.GetCurrentThreadId());
        if (NativeMethods.SetThreadDesktop(inputDesktop))
        {
            try
            {
                return action();
            }
            finally
            {
                if (originalDesktop != IntPtr.Zero)
                {
                    _ = NativeMethods.SetThreadDesktop(originalDesktop);
                }
                _ = NativeMethods.CloseDesktop(inputDesktop);
            }
        }

        // Calling thread already owns windows/hooks (e.g. WinForms UI thread); retry once on a clean worker thread.
        (uint Sent, int Win32Error) workerResult = (0, Marshal.GetLastWin32Error());
        var worker = new Thread(() =>
        {
            IntPtr workerOrig = NativeMethods.GetThreadDesktop(NativeMethods.GetCurrentThreadId());
            if (NativeMethods.SetThreadDesktop(inputDesktop))
            {
                try
                {
                    workerResult = action();
                }
                finally
                {
                    if (workerOrig != IntPtr.Zero)
                    {
                        _ = NativeMethods.SetThreadDesktop(workerOrig);
                    }
                }
            }
            else
            {
                workerResult = (0, Marshal.GetLastWin32Error());
            }
        })
        {
            IsBackground = true,
            Name = "DeskDock-InputDesktopRetry"
        };
        worker.Start();
        worker.Join(TimeSpan.FromMilliseconds(20));
        _ = NativeMethods.CloseDesktop(inputDesktop);
        return workerResult;
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) == 1)
        {
            return;
        }

        try
        {
            FlushPendingMove();
        }
        catch
        {
            // Ignore input injection errors during teardown.
        }
        SignalPacerSafe();
        _pacerThread?.Join(TimeSpan.FromMilliseconds(500));
        _wakeSignal?.Dispose();
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct INPUT
    {
        public uint Type;
        public InputUnion Union;
    }

    // Must include MOUSEINPUT, KEYBDINPUT, and HARDWAREINPUT so Marshal.SizeOf<INPUT>() == 40 on x64.
    [StructLayout(LayoutKind.Explicit)]
    internal struct InputUnion
    {
        [FieldOffset(0)]
        public MOUSEINPUT Mouse;
        [FieldOffset(0)]
        public KEYBDINPUT Keyboard;
        [FieldOffset(0)]
        public HARDWAREINPUT Hardware;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct MOUSEINPUT
    {
        public int Dx;
        public int Dy;
        public uint MouseData;
        public uint DwFlags;
        public uint Time;
        public nint DwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct KEYBDINPUT
    {
        public ushort WVk;
        public ushort WScan;
        public uint DwFlags;
        public uint Time;
        public nint DwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct HARDWAREINPUT
    {
        public uint UMsg;
        public ushort WParamL;
        public ushort WParamH;
    }

    private static class NativeMethods
    {
        [DllImport("user32.dll", SetLastError = true)]
        internal static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern IntPtr OpenInputDesktop(
            uint dwFlags,
            [MarshalAs(UnmanagedType.Bool)] bool fInherit,
            uint dwDesiredAccess);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool SetThreadDesktop(IntPtr hDesktop);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool CloseDesktop(IntPtr hDesktop);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern IntPtr GetThreadDesktop(uint dwThreadId);

        [DllImport("kernel32.dll")]
        internal static extern uint GetCurrentThreadId();

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        internal static extern IntPtr CreateWaitableTimerExW(
            IntPtr lpTimerAttributes,
            string? lpTimerName,
            uint dwFlags,
            uint dwDesiredAccess);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool SetWaitableTimer(
            IntPtr hTimer,
            ref long lpDueTime,
            int lPeriod,
            IntPtr pfnCompletionRoutine,
            IntPtr lpArgToCompletionRoutine,
            [MarshalAs(UnmanagedType.Bool)] bool fResume);

        [DllImport("kernel32.dll", SetLastError = true)]
        internal static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool CloseHandle(IntPtr hObject);

        [DllImport("user32.dll")]
        internal static extern void mouse_event(uint dwFlags, int dx, int dy, uint dwData, nint dwExtraInfo);

        [DllImport("user32.dll")]
        internal static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, nint dwExtraInfo);

        [StructLayout(LayoutKind.Sequential)]
        internal struct POINT
        {
            public int X;
            public int Y;
        }

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool GetCursorPos(out POINT lpPoint);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool SetCursorPos(int x, int y);

        [DllImport("user32.dll")]
        internal static extern nint GetCapture();

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool ReleaseCapture();

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool IsWindow(nint hWnd);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool IsWindowVisible(nint hWnd);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool IsIconic(nint hWnd);
    }
}
