using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using DeskDock.Protocol;

namespace DeskDock.Core.Security;

public sealed record PairedDeviceRecord(
    string DeviceId,
    string DeviceName,
    string TokenHashSha256,
    DateTimeOffset PairedAtUtc);

public sealed record PairingAttemptResult(
    bool Succeeded,
    string? ErrorCode,
    string? ErrorMessage,
    string? DeviceId,
    string? Token,
    int? RetryAfterSeconds);

/// <summary>
/// Manages short-lived 6-digit pairing PINs, brute-force rate limiting, and DPAPI-encrypted device tokens.
/// </summary>
public sealed class PairingService : IPairingService
{
    private static readonly TimeSpan PinLifetime = TimeSpan.FromMinutes(3);
    private static readonly TimeSpan LockoutDuration = TimeSpan.FromSeconds(60);
    private const int MaxFailedAttempts = 5;

    private readonly string _tokensFilePath;
    private readonly object _gate = new();
    private readonly ConcurrentDictionary<string, FailedAttemptTracker> _failedAttempts = new(StringComparer.OrdinalIgnoreCase);

    private List<PairedDeviceRecord> _pairedDevices = [];
    private string _currentPin = string.Empty;
    private DateTimeOffset _pinExpiresAtUtc;

    public string CertificateFingerprintSha256 { get; }

    public PairingService(string storageDirectory, string certificateFingerprintSha256)
    {
        Directory.CreateDirectory(storageDirectory);
        _tokensFilePath = Path.Combine(storageDirectory, "paired-devices.dpapi");
        CertificateFingerprintSha256 = certificateFingerprintSha256;

        LoadTokens();
        RotatePin();
    }

    public string CurrentPin
    {
        get
        {
            lock (_gate)
            {
                if (DateTimeOffset.UtcNow >= _pinExpiresAtUtc)
                {
                    RotatePinUnsafe();
                }

                return _currentPin;
            }
        }
    }

    public DateTimeOffset PinExpiresAtUtc
    {
        get
        {
            lock (_gate)
            {
                if (DateTimeOffset.UtcNow >= _pinExpiresAtUtc)
                {
                    RotatePinUnsafe();
                }

                return _pinExpiresAtUtc;
            }
        }
    }

    public IReadOnlyList<PairedDeviceRecord> GetPairedDevices()
    {
        lock (_gate)
        {
            return _pairedDevices.ToList();
        }
    }

    public string RotatePin()
    {
        lock (_gate)
        {
            return RotatePinUnsafe();
        }
    }

    public PairingAttemptResult TryPair(string clientKey, string pin, string deviceName)
    {
        if (string.IsNullOrWhiteSpace(pin) || string.IsNullOrWhiteSpace(deviceName))
        {
            return new PairingAttemptResult(false, "INVALID_PAYLOAD", "PIN and deviceName are required.", null, null, null);
        }

        var tracker = _failedAttempts.GetOrAdd(clientKey, _ => new FailedAttemptTracker());
        lock (tracker)
        {
            if (tracker.LockedUntilUtc > DateTimeOffset.UtcNow)
            {
                int waitSeconds = (int)Math.Ceiling((tracker.LockedUntilUtc - DateTimeOffset.UtcNow).TotalSeconds);
                return new PairingAttemptResult(false, "RATE_LIMITED", "Too many failed pairing attempts.", null, null, Math.Max(1, waitSeconds));
            }
        }

        lock (_gate)
        {
            if (DateTimeOffset.UtcNow >= _pinExpiresAtUtc)
            {
                RotatePinUnsafe();
                return new PairingAttemptResult(false, "INVALID_PIN", "Pairing PIN expired. Enter the refreshed PIN shown on PC.", null, null, null);
            }

            if (!CryptographicOperations.FixedTimeEquals(
                Encoding.UTF8.GetBytes(_currentPin),
                Encoding.UTF8.GetBytes(pin.Trim())))
            {
                lock (tracker)
                {
                    tracker.FailureCount++;
                    if (tracker.FailureCount >= MaxFailedAttempts)
                    {
                        tracker.LockedUntilUtc = DateTimeOffset.UtcNow.Add(LockoutDuration);
                        tracker.FailureCount = 0;
                        return new PairingAttemptResult(false, "RATE_LIMITED", "Too many failed pairing attempts.", null, null, (int)LockoutDuration.TotalSeconds);
                    }
                }

                return new PairingAttemptResult(false, "INVALID_PIN", "Incorrect pairing PIN.", null, null, null);
            }

            lock (tracker)
            {
                tracker.FailureCount = 0;
                tracker.LockedUntilUtc = DateTimeOffset.MinValue;
            }

            string rawToken = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
                .TrimEnd('=')
                .Replace('+', '-')
                .Replace('/', '_');
            string deviceId = Guid.NewGuid().ToString("N");
            string tokenHash = HashToken(rawToken);

            _pairedDevices.Add(new PairedDeviceRecord(
                DeviceId: deviceId,
                DeviceName: deviceName.Trim(),
                TokenHashSha256: tokenHash,
                PairedAtUtc: DateTimeOffset.UtcNow));

            SaveTokensUnsafe();
            RotatePinUnsafe(); // Single-use PIN rotation after successful pair.

            return new PairingAttemptResult(true, null, null, deviceId, rawToken, null);
        }
    }

    public PairedDeviceRecord? ValidateBearerToken(string? rawToken)
    {
        if (string.IsNullOrWhiteSpace(rawToken))
        {
            return null;
        }

        byte[] candidateHash = SHA256.HashData(Encoding.UTF8.GetBytes(rawToken.Trim()));
        lock (_gate)
        {
            foreach (var record in _pairedDevices)
            {
                byte[] storedHash = Convert.FromHexString(record.TokenHashSha256);
                if (CryptographicOperations.FixedTimeEquals(candidateHash, storedHash))
                {
                    return record;
                }
            }
        }

        return null;
    }

    public bool RevokeDevice(string deviceId)
    {
        lock (_gate)
        {
            int removed = _pairedDevices.RemoveAll(d => string.Equals(d.DeviceId, deviceId, StringComparison.OrdinalIgnoreCase));
            if (removed > 0)
            {
                SaveTokensUnsafe();
                return true;
            }

            return false;
        }
    }

    public void RevokeAll()
    {
        lock (_gate)
        {
            _pairedDevices.Clear();
            SaveTokensUnsafe();
        }
    }

    private string RotatePinUnsafe()
    {
        int value = RandomNumberGenerator.GetInt32(0, 1_000_000);
        _currentPin = value.ToString("D6");
        _pinExpiresAtUtc = DateTimeOffset.UtcNow.Add(PinLifetime);
        return _currentPin;
    }

    private static string HashToken(string rawToken) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(rawToken)));

    private void LoadTokens()
    {
        if (!File.Exists(_tokensFilePath))
        {
            return;
        }

        try
        {
            byte[] decrypted = DpapiUtility.Unprotect(File.ReadAllBytes(_tokensFilePath));
            var loaded = JsonSerializer.Deserialize<List<PairedDeviceRecord>>(decrypted, ProtocolConstants.JsonOptions);
            if (loaded is not null)
            {
                _pairedDevices = loaded;
            }
        }
        catch
        {
            _pairedDevices = [];
        }
    }

    private void SaveTokensUnsafe()
    {
        byte[] jsonBytes = JsonSerializer.SerializeToUtf8Bytes(_pairedDevices, ProtocolConstants.JsonOptions);
        byte[] encrypted = DpapiUtility.Protect(jsonBytes);
        File.WriteAllBytes(_tokensFilePath, encrypted);
    }

    private sealed class FailedAttemptTracker
    {
        public int FailureCount { get; set; }
        public DateTimeOffset LockedUntilUtc { get; set; } = DateTimeOffset.MinValue;
    }
}

