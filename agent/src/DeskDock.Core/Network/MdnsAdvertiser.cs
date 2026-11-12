using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using DeskDock.Core.Configuration;
using DeskDock.Protocol;
using Makaretu.Dns;

namespace DeskDock.Core.Network;

/// <summary>
/// Advertises DeskDock on the local Wi-Fi network via mDNS (_deskdock._tcp) and resolves active LAN IPv4 addresses.
/// </summary>
public sealed class MdnsAdvertiser : IDisposable
{
    private readonly int _port;
    private readonly string _fingerprintPrefix;
    private readonly object _syncGate = new();
    private string _deviceName;
    private ServiceDiscovery? _serviceDiscovery;
    private ServiceProfile? _serviceProfile;

    public MdnsAdvertiser(int port, string certificateFingerprintSha256, string? deviceName = null)
    {
        _port = port;
        _fingerprintPrefix = certificateFingerprintSha256.Length >= 16
            ? certificateFingerprintSha256[..16]
            : certificateFingerprintSha256;
        _deviceName = AgentOptions.ResolveDeviceName(deviceName);
    }

    public bool IsAdvertising { get; private set; }
    public string? LastError { get; private set; }

    public void UpdateDeviceName(string? deviceName)
    {
        string resolved = AgentOptions.ResolveDeviceName(deviceName);
        lock (_syncGate)
        {
            if (string.Equals(_deviceName, resolved, StringComparison.Ordinal))
            {
                return;
            }

            _deviceName = resolved;
            if (IsAdvertising)
            {
                Start();
            }
        }
    }

    public void Start()
    {
        lock (_syncGate)
        {
            try
            {
                Stop();
                string instanceName = _deviceName.Length <= 63 ? _deviceName : _deviceName[..63];
                _serviceDiscovery = new ServiceDiscovery();
                _serviceProfile = new ServiceProfile(
                    instanceName: instanceName,
                    serviceName: ProtocolConstants.MdnsServiceType,
                    port: (ushort)_port);
                _serviceProfile.AddProperty("ver", ProtocolConstants.CurrentVersion.ToString());
                _serviceProfile.AddProperty("fp", _fingerprintPrefix);
                _serviceProfile.AddProperty("name", _deviceName);

                _serviceDiscovery.Advertise(_serviceProfile);
                IsAdvertising = true;
                LastError = null;
            }
            catch (Exception ex)
            {
                IsAdvertising = false;
                LastError = ex.Message;
            }
        }
    }

    public void Stop()
    {
        lock (_syncGate)
        {
            try
            {
                if (_serviceDiscovery is not null && _serviceProfile is not null)
                {
                    _serviceDiscovery.Unadvertise(_serviceProfile);
                }
            }
            catch
            {
                // Ignore shutdown mDNS cleanup exceptions.
            }
            finally
            {
                _serviceDiscovery?.Dispose();
                _serviceDiscovery = null;
                _serviceProfile = null;
                IsAdvertising = false;
            }
        }
    }

    private static readonly string[] ExcludedAdapterKeywords =
    [
        "virtual", "hyper-v", "vethernet", "wsl", "vmware", "virtualbox",
        "loopback", "tunnel", "tap-", "openvpn", "wireguard", "twingate",
        "cloudflare", "warp", "zerotier", "tailscale"
    ];

    public static IReadOnlyList<string> GetLocalLanIPv4Addresses()
    {
        var candidates = new List<(int Score, string Ip)>();
        foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (ni.OperationalStatus != OperationalStatus.Up ||
                ni.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel)
            {
                continue;
            }

            string combinedName = $"{ni.Name} {ni.Description}".ToLowerInvariant();
            if (ExcludedAdapterKeywords.Any(combinedName.Contains))
            {
                continue;
            }

            var ipProps = ni.GetIPProperties();
            bool hasGateway = ipProps.GatewayAddresses.Any(g =>
                g.Address.AddressFamily == AddressFamily.InterNetwork &&
                !IPAddress.Any.Equals(g.Address));

            int score = (hasGateway ? 10 : 0) +
                        (ni.NetworkInterfaceType == NetworkInterfaceType.Wireless80211 ? 5 : 0);

            foreach (var unicast in ipProps.UnicastAddresses)
            {
                if (unicast.Address.AddressFamily != AddressFamily.InterNetwork)
                {
                    continue;
                }

                if (IsPrivateLanAddress(unicast.Address))
                {
                    candidates.Add((score, unicast.Address.ToString()));
                }
            }
        }

        return candidates
            .OrderByDescending(c => c.Score)
            .Select(c => c.Ip)
            .Distinct(StringComparer.Ordinal)
            .ToList();
    }

    public static bool IsPrivateLanAddress(IPAddress address)
    {
        if (address.IsIPv4MappedToIPv6)
        {
            address = address.MapToIPv4();
        }

        if (IPAddress.IsLoopback(address))
        {
            return true;
        }

        if (address.AddressFamily != AddressFamily.InterNetwork)
        {
            return address.IsIPv6LinkLocal || address.IsIPv6SiteLocal;
        }

        byte[] bytes = address.GetAddressBytes();
        return bytes[0] == 10 ||
               (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
               (bytes[0] == 192 && bytes[1] == 168);
    }

    public void Dispose() => Stop();
}

