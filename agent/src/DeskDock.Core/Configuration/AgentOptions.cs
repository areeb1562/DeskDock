using DeskDock.Protocol;

namespace DeskDock.Core.Configuration;

public sealed record AgentOptions
{
    public int Port { get; init; } = ProtocolConstants.DefaultPort;
    public bool LaunchOnStartup { get; init; }
    public string? DeviceName { get; init; }

    public static string ResolveDeviceName(string? configuredName) =>
        string.IsNullOrWhiteSpace(configuredName)
            ? Environment.MachineName
            : configuredName.Trim();
}

