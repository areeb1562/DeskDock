using System.Runtime.InteropServices;

namespace DeskDock.Core.Audio;

public interface IAudioPolicySwitcher
{
    void SetDefaultEndpoint(string deviceId);
}

/// <summary>
/// Switches the active Windows default audio playback endpoint using the internal Windows 10/11 IPolicyConfig COM interface.
/// </summary>
public sealed class ComPolicyConfigSwitcher : IAudioPolicySwitcher
{
    private enum ERole : uint
    {
        Console = 0,
        Multimedia = 1,
        Communications = 2
    }

    [ComImport]
    [Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")]
    private class PolicyConfigClient
    {
    }

    [ComImport]
    [Guid("F8679F50-850A-41CF-9C72-430F290290C8")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPolicyConfig
    {
        [PreserveSig] int GetMixFormat();
        [PreserveSig] int GetDeviceFormat();
        [PreserveSig] int ResetDeviceFormat();
        [PreserveSig] int SetDeviceFormat();
        [PreserveSig] int GetProcessingPeriod();
        [PreserveSig] int SetProcessingPeriod();
        [PreserveSig] int GetShareMode();
        [PreserveSig] int SetShareMode();
        [PreserveSig] int GetPropertyValue();
        [PreserveSig] int SetPropertyValue();

        [PreserveSig]
        int SetDefaultEndpoint(
            [In, MarshalAs(UnmanagedType.LPWStr)] string wszDeviceId,
            [In] ERole eRole);

        [PreserveSig] int SetEndpointVisibility();
    }

    public void SetDefaultEndpoint(string deviceId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(deviceId);

        var policyConfig = (IPolicyConfig)new PolicyConfigClient();
        try
        {
            foreach (ERole role in Enum.GetValues<ERole>())
            {
                int hr = policyConfig.SetDefaultEndpoint(deviceId, role);
                if (hr != 0)
                {
                    Marshal.ThrowExceptionForHR(hr);
                }
            }
        }
        finally
        {
            if (Marshal.IsComObject(policyConfig))
            {
                Marshal.ReleaseComObject(policyConfig);
            }
        }
    }
}

