namespace DeskDock.Core.Security;

/// <summary>
/// Manages local pairing PINs, TLS certificate fingerprint, and issued device tokens.
/// Implemented in Phase 2.
/// </summary>
public interface IPairingService
{
    string CurrentPin { get; }
    string CertificateFingerprintSha256 { get; }
}

