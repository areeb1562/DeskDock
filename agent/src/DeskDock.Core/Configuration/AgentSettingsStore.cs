using System.Text.Json;
using DeskDock.Protocol;
using Microsoft.Win32;

namespace DeskDock.Core.Configuration;

public static class AgentStoragePaths
{
    public static string GetAppDataDirectory()
    {
        string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return Path.Combine(localAppData, "DeskDock");
    }
}

public sealed class AgentSettingsStore
{
    private readonly string _settingsPath;

    public AgentSettingsStore(string? storageDirectory = null)
    {
        string dir = storageDirectory ?? AgentStoragePaths.GetAppDataDirectory();
        Directory.CreateDirectory(dir);
        _settingsPath = Path.Combine(dir, "settings.json");
    }

    public AgentOptions Load()
    {
        if (!File.Exists(_settingsPath))
        {
            return new AgentOptions();
        }

        try
        {
            string json = File.ReadAllText(_settingsPath);
            return JsonSerializer.Deserialize<AgentOptions>(json, ProtocolConstants.JsonOptions) ?? new AgentOptions();
        }
        catch
        {
            return new AgentOptions();
        }
    }

    public void Save(AgentOptions options)
    {
        string json = JsonSerializer.Serialize(options, ProtocolConstants.JsonOptions);
        File.WriteAllText(_settingsPath, json);
    }
}

public static class WindowsStartupManager
{
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "DeskDockAgent";

    public static bool IsEnabled()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: false);
        return key?.GetValue(ValueName) is string val && !string.IsNullOrWhiteSpace(val);
    }

    public static void SetEnabled(bool enabled, string? executablePath = null)
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true)
            ?? throw new InvalidOperationException("Unable to open Windows user startup registry key.");

        if (enabled)
        {
            string path = executablePath ?? Environment.ProcessPath
                ?? throw new InvalidOperationException("Unable to determine agent executable path.");
            key.SetValue(ValueName, $"\"{path}\" --minimized");
        }
        else
        {
            key.DeleteValue(ValueName, throwOnMissingValue: false);
        }
    }
}

