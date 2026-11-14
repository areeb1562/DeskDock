using System.Diagnostics;
using System.Text;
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
            // If running elevated, create an elevated scheduled task on logon (HKCU Run fails for elevated exes)
            if (TryCreateScheduledTask(path))
            {
                try
                {
                    using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true);
                    key?.DeleteValue(ValueName, throwOnMissingValue: false);
                }
                catch
                {
                }
                return;
            }

            using var regKey = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true)
                ?? throw new InvalidOperationException("Unable to open Windows user startup registry key.");
            regKey.SetValue(ValueName, $"\"{path}\" --minimized");
        }
        else
        {
            DeleteScheduledTask();
            try
            {
                using var regKey = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true);
                regKey?.DeleteValue(ValueName, throwOnMissingValue: false);
            }
            catch
            {
            }
        }
    }

    private static bool TryCreateScheduledTask(string executablePath)
    {
        string tempXml = Path.Combine(Path.GetTempPath(), $"DeskDock_Task_{Guid.NewGuid():N}.xml");
        try
        {
            string xmlContent = $@"<?xml version=""1.0"" encoding=""UTF-16""?>
<Task version=""1.2"" xmlns=""http://schemas.microsoft.com/windows/2004/02/mit/task"">
  <RegistrationInfo>
    <Description>DeskDock Companion Agent startup task with elevated permissions</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id=""Author"">
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>4</Priority>
  </Settings>
  <Actions Context=""Author"">
    <Exec>
      <Command>{executablePath}</Command>
      <Arguments>--minimized</Arguments>
    </Exec>
  </Actions>
</Task>";
            File.WriteAllText(tempXml, xmlContent, Encoding.Unicode);

            var psi = new ProcessStartInfo("schtasks.exe")
            {
                CreateNoWindow = true,
                UseShellExecute = false
            };
            psi.ArgumentList.Add("/create");
            psi.ArgumentList.Add("/tn");
            psi.ArgumentList.Add(TaskName);
            psi.ArgumentList.Add("/xml");
            psi.ArgumentList.Add(tempXml);
            psi.ArgumentList.Add("/f");

            using var proc = Process.Start(psi);
            proc?.WaitForExit(4000);
            return proc?.ExitCode == 0;
        }
        catch
        {
            return false;
        }
        finally
        {
            try
            {
                if (File.Exists(tempXml))
                {
                    File.Delete(tempXml);
                }
            }
            catch
            {
            }
        }
    }

    private static void DeleteScheduledTask()
    {
        try
        {
            var psi = new ProcessStartInfo("schtasks.exe")
            {
                CreateNoWindow = true,
                UseShellExecute = false
            };
            psi.ArgumentList.Add("/delete");
            psi.ArgumentList.Add("/tn");
            psi.ArgumentList.Add(TaskName);
            psi.ArgumentList.Add("/f");
            using var proc = Process.Start(psi);
            proc?.WaitForExit(3000);
        }
        catch
        {
        }
    }

    private static bool IsTaskScheduled()
    {
        try
        {
            var psi = new ProcessStartInfo("schtasks.exe")
            {
                CreateNoWindow = true,
                UseShellExecute = false
            };
            psi.ArgumentList.Add("/query");
            psi.ArgumentList.Add("/tn");
            psi.ArgumentList.Add(TaskName);

            using var proc = Process.Start(psi);
            proc?.WaitForExit(2000);
            return proc?.ExitCode == 0;
        }
        catch
        {
            return false;
        }
    }
}

