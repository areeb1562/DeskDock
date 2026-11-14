using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using DeskDock.Core.Apps;
using DeskDock.Core.Audio;
using DeskDock.Core.Configuration;
using DeskDock.Core.Display;
using DeskDock.Core.Media;
using DeskDock.Protocol;

namespace DeskDock.Agent;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        if (args.Contains("--probe-audio", StringComparer.OrdinalIgnoreCase))
        {
            return ProbeAudioAsync().GetAwaiter().GetResult();
        }

        if (args.Contains("--probe-display", StringComparer.OrdinalIgnoreCase))
        {
            return ProbeDisplayAsync().GetAwaiter().GetResult();
        }

        if (args.Contains("--probe-media", StringComparer.OrdinalIgnoreCase))
        {
            return ProbeMediaAsync().GetAwaiter().GetResult();
        }

        if (args.Contains("--probe-apps", StringComparer.OrdinalIgnoreCase))
        {
            return ProbeAppsAsync().GetAwaiter().GetResult();
        }

        using var instanceMutex = new Mutex(initiallyOwned: true, @"Local\DeskDock.Agent.SingleInstance", out bool createdNew);
        if (!createdNew)
        {
            MessageBox.Show(
                "DeskDock Companion Agent is already running in the system tray.",
                "DeskDock",
                MessageBoxButtons.OK,
                MessageBoxIcon.Information);
            return 0;
        }

        ApplicationConfiguration.Initialize();
        ConfigureProcessPerformance();

        try
        {
            if (WindowsStartupManager.IsEnabled())
            {
                WindowsStartupManager.SetEnabled(true);
            }
        }
        catch
        {
        }

        bool startMinimized = args.Contains("--minimized", StringComparer.OrdinalIgnoreCase);
        Application.Run(new AgentTrayContext(startMinimized));
        return 0;
    }

    private static async Task<int> ProbeAudioAsync()
    {
        using var engine = new WindowsAudioEngine();
        var state = await engine.GetStateAsync();
        Console.WriteLine(JsonSerializer.Serialize(state, ProtocolConstants.JsonOptions));
        return 0;
    }

    private static async Task<int> ProbeDisplayAsync()
    {
        var engine = new WindowsDisplayEngine();
        var displays = await engine.GetDisplaysAsync();
        var screens = await engine.GetScreensAsync();
        Console.WriteLine(JsonSerializer.Serialize(new { displays, screens }, ProtocolConstants.JsonOptions));
        return 0;
    }

    private static async Task<int> ProbeMediaAsync()
    {
        using var engine = new WindowsMediaEngine();
        var media = await engine.GetStateAsync();
        Console.WriteLine(JsonSerializer.Serialize(media, ProtocolConstants.JsonOptions));
        return 0;
    }

    private static async Task<int> ProbeAppsAsync()
    {
        using var engine = new WindowsAppLauncherEngine();
        var state = await engine.GetStateAsync();
        var summary = state.Apps.Select(a => new { a.Id, a.Name, a.IsPinned, a.IsOpen, hasIcon = !string.IsNullOrEmpty(a.IconBase64) });
        Console.WriteLine(JsonSerializer.Serialize(summary, ProtocolConstants.JsonOptions));
        return 0;
    }

    private static void ConfigureProcessPerformance()
    {
        try
        {
            Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.AboveNormal;
        }
        catch
        {
            // Ignore if priority elevation is restricted
        }

        try
        {
            // Set 1ms system timer resolution for ultra-low latency background pacer ticks
            _ = timeBeginPeriod(1);
        }
        catch
        {
        }

        try
        {
            // Disable Windows 11 EcoQoS (Efficiency Mode) and timer resolution throttling when minimized
            var throttling = new PROCESS_POWER_THROTTLING_STATE
            {
                Version = 1,
                ControlMask = 0x1 | 0x4, // PROCESS_POWER_THROTTLING_EXECUTION_SPEED | PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION
                StateMask = 0             // Disable throttling
            };
            int size = Marshal.SizeOf<PROCESS_POWER_THROTTLING_STATE>();
            nint ptr = Marshal.AllocHGlobal(size);
            try
            {
                Marshal.StructureToPtr(throttling, ptr, false);
                _ = SetProcessInformation(Process.GetCurrentProcess().Handle, ProcessPowerThrottling, ptr, (uint)size);
            }
            finally
            {
                Marshal.FreeHGlobal(ptr);
            }
        }
        catch
        {
            // EcoQoS API not supported on older Windows builds
        }
    }

    private const int ProcessPowerThrottling = 0x4;

    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_POWER_THROTTLING_STATE
    {
        public uint Version;
        public uint ControlMask;
        public uint StateMask;
    }

    [DllImport("winmm.dll", EntryPoint = "timeBeginPeriod", SetLastError = true)]
    private static extern uint timeBeginPeriod(uint uMilliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetProcessInformation(
        nint hProcess,
        int ProcessInformationClass,
        nint ProcessInformation,
        uint ProcessInformationSize);
}
