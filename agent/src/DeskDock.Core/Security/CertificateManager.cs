using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace DeskDock.Core.Security;

/// <summary>
/// Generates, stores (DPAPI-protected), and loads the local self-signed TLS certificate for wss:// pinning.
/// </summary>
public static class CertificateManager
{
    public static X509Certificate2 LoadOrCreateCertificate(string storageDirectory)
    {
        Directory.CreateDirectory(storageDirectory);
        string pfxPath = Path.Combine(storageDirectory, "agent-tls.pfx");
        string keyPath = Path.Combine(storageDirectory, "agent-tls.key.dpapi");

        if (File.Exists(pfxPath) && File.Exists(keyPath))
        {
            try
            {
                string password = Encoding.UTF8.GetString(DpapiUtility.Unprotect(File.ReadAllBytes(keyPath)));
                var existing = X509CertificateLoader.LoadPkcs12FromFile(
                    pfxPath,
                    password,
                    X509KeyStorageFlags.Exportable | X509KeyStorageFlags.UserKeySet);

                if (existing.NotAfter > DateTime.UtcNow.AddDays(30))
                {
                    return existing;
                }

                existing.Dispose();
            }
            catch
            {
                // Regenerate certificate cleanly if local key store cannot be decrypted.
            }
        }

        string newPassword = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32));
        using var rsa = RSA.Create(2048);
        var request = new CertificateRequest(
            $"CN=DeskDock-{Environment.MachineName}",
            rsa,
            HashAlgorithmName.SHA256,
            RSASignaturePadding.Pkcs1);

        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, false));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(
            X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.KeyEncipherment,
            critical: true));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(
            [new Oid("1.3.6.1.5.5.7.3.1")], // Server Authentication
            critical: false));

        var sanBuilder = new SubjectAlternativeNameBuilder();
        sanBuilder.AddDnsName(Environment.MachineName);
        sanBuilder.AddDnsName("localhost");
        sanBuilder.AddIpAddress(IPAddress.Loopback);
        request.CertificateExtensions.Add(sanBuilder.Build());

        using var generated = request.CreateSelfSigned(
            DateTimeOffset.UtcNow.AddDays(-1),
            DateTimeOffset.UtcNow.AddYears(5));

        byte[] pfxBytes = generated.Export(X509ContentType.Pkcs12, newPassword);
        File.WriteAllBytes(pfxPath, pfxBytes);
        File.WriteAllBytes(keyPath, DpapiUtility.Protect(Encoding.UTF8.GetBytes(newPassword)));

        return X509CertificateLoader.LoadPkcs12(
            pfxBytes,
            newPassword,
            X509KeyStorageFlags.Exportable | X509KeyStorageFlags.UserKeySet);
    }

    public static string GetSha256Fingerprint(X509Certificate2 certificate)
    {
        byte[] hash = SHA256.HashData(certificate.RawData);
        return Convert.ToHexString(hash).ToLowerInvariant();
    }
}

