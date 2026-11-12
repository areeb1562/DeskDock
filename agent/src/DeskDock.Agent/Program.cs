using System.Text.Json;
using DeskDock.Core.Apps;
using DeskDock.Core.Audio;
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
}
