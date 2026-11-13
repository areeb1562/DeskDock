using System.Diagnostics;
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
    private const string TaskName = "DeskDockAgent";
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "DeskDockAgent";

    public static bool IsEnabled()
    {
        if (IsTaskScheduled())
        {
            return true;
        }

        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: false);
        return key?.GetValue(ValueName) is string val && !string.IsNullOrWhiteSpace(val);
    }

    public static void SetEnabled(bool enabled, string? executablePath = null)
    {
        string path = executablePath ?? Environment.ProcessPath
            ?? throw new InvalidOperationException("Unable to determine agent executable path.");

        if (enabled)
        {
            if (IsAdministrator())
            {
                try
                {
                    using var proc = Process.Start(new ProcessStartInfo
                    {
                        FileName = "schtasks.exe",
                        Arguments = $"/create /tn \"{TaskName}\" /tr \"\\\"{path}\\\" --minimized\" /sc onlogon /rl highest /f",
                        CreateNoWindow = true,
                        UseShellExecute = false
                    });
                    proc?.WaitForExit(3000);
                    if (proc?.ExitCode == 0)
                    {
                        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true);
                        key?.DeleteValue(ValueName, throwOnMissingValue: false);
                        return;
                    }
                }
                catch
                {
                }
            }

            using var regKey = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true)
                ?? throw new InvalidOperationException("Unable to open Windows user startup registry key.");
            regKey.SetValue(ValueName, $"\"{path}\" --minimized");
        }
        else
        {
            try
            {
                using var proc = Process.Start(new ProcessStartInfo
                {
                    FileName = "schtasks.exe",
                    Arguments = $"/delete /tn \"{TaskName}\" /f",
                    CreateNoWindow = true,
                    UseShellExecute = false
                });
                proc?.WaitForExit(3000);
            }
            catch
            {
            }

            using var regKey = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true);
            regKey?.DeleteValue(ValueName, throwOnMissingValue: false);
        }
    }

    private static bool IsAdministrator()
    {
        try
        {
            using var identity = System.Security.Principal.WindowsIdentity.GetCurrent();
            var principal = new System.Security.Principal.WindowsPrincipal(identity);
            return principal.IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);
        }
        catch
        {
            return false;
        }
    }

    private static bool IsTaskScheduled()
    {
        try
        {
            using var proc = Process.Start(new ProcessStartInfo
            {
                FileName = "schtasks.exe",
                Arguments = $"/query /tn \"{TaskName}\"",
                CreateNoWindow = true,
                UseShellExecute = false
            });
            proc?.WaitForExit(2000);
            return proc?.ExitCode == 0;
        }
        catch
        {
            return false;
        }
    }
}

