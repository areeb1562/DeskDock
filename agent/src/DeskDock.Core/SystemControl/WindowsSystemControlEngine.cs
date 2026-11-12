using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace DeskDock.Core.SystemControl;

public interface ISystemPowerPlatform
{
    void LockWorkstation();
    void Sleep();
    void Shutdown();
    void Restart();
}

/// <summary>
/// Executes strictly allowlisted Windows power and workstation control actions without arbitrary shell commands.
/// </summary>
public sealed class WindowsSystemPowerPlatform : ISystemPowerPlatform
{
    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool LockWorkStation();

    [DllImport("powrprof.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetSuspendState(
        [MarshalAs(UnmanagedType.Bool)] bool hibernate,
        [MarshalAs(UnmanagedType.Bool)] bool forceCritical,
        [MarshalAs(UnmanagedType.Bool)] bool disableWakeEvent);

    public void LockWorkstation()
    {
        if (!LockWorkStation())
        {
            throw new Win32Exception(Marshal.GetLastWin32Error(), "LockWorkStation failed.");
        }
    }

    public void Sleep()
    {
        if (!SetSuspendState(hibernate: false, forceCritical: false, disableWakeEvent: false))
        {
            throw new Win32Exception(Marshal.GetLastWin32Error(), "SetSuspendState failed.");
        }
    }

    public void Shutdown() => RunFixedShutdownCommand("/s");

    public void Restart() => RunFixedShutdownCommand("/r");

    private static void RunFixedShutdownCommand(string modeFlag)
    {
        var startInfo = new ProcessStartInfo("shutdown.exe")
        {
            UseShellExecute = false,
            CreateNoWindow = true
        };
        startInfo.ArgumentList.Add(modeFlag);
        startInfo.ArgumentList.Add("/t");
        startInfo.ArgumentList.Add("0");

        using var process = Process.Start(startInfo)
            ?? throw new InvalidOperationException("Failed to start Windows shutdown process.");
    }
}

public sealed class WindowsSystemControlEngine(ISystemPowerPlatform? platform = null) : ISystemControlEngine
{
    private readonly ISystemPowerPlatform _platform = platform ?? new WindowsSystemPowerPlatform();

    public Task LockWorkstationAsync(CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        _platform.LockWorkstation();
        return Task.CompletedTask;
    }

    public Task SleepAsync(CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        _platform.Sleep();
        return Task.CompletedTask;
    }

    public Task ShutdownAsync(CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        _platform.Shutdown();
        return Task.CompletedTask;
    }

    public Task RestartAsync(CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        _platform.Restart();
        return Task.CompletedTask;
    }
}

