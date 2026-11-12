using System.ComponentModel;
using System.Runtime.InteropServices;

namespace DeskDock.Core.Security;

/// <summary>
/// Encrypts and decrypts per-user secrets on Windows using DPAPI (CryptProtectData / CryptUnprotectData).
/// </summary>
internal static class DpapiUtility
{
    private const uint CryptProtectUiForbidden = 0x01;

    [StructLayout(LayoutKind.Sequential)]
    private struct DataBlob
    {
        public int CbData;
        public IntPtr PbData;
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptProtectData(
        ref DataBlob pDataIn,
        string? szDataDescr,
        IntPtr pOptionalEntropy,
        IntPtr pvReserved,
        IntPtr pPromptStruct,
        uint dwFlags,
        out DataBlob pDataOut);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptUnprotectData(
        ref DataBlob pDataIn,
        IntPtr ppszDataDescr,
        IntPtr pOptionalEntropy,
        IntPtr pvReserved,
        IntPtr pPromptStruct,
        uint dwFlags,
        out DataBlob pDataOut);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr LocalFree(IntPtr hMem);

    public static byte[] Protect(byte[] plaintext)
    {
        ArgumentNullException.ThrowIfNull(plaintext);
        var input = new DataBlob();
        var output = new DataBlob();

        try
        {
            input.CbData = plaintext.Length;
            input.PbData = Marshal.AllocHGlobal(plaintext.Length);
            Marshal.Copy(plaintext, 0, input.PbData, plaintext.Length);

            if (!CryptProtectData(ref input, "DeskDock", IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, CryptProtectUiForbidden, out output))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "DPAPI CryptProtectData failed.");
            }

            byte[] result = new byte[output.CbData];
            Marshal.Copy(output.PbData, result, 0, output.CbData);
            return result;
        }
        finally
        {
            if (input.PbData != IntPtr.Zero)
            {
                Marshal.FreeHGlobal(input.PbData);
            }

            if (output.PbData != IntPtr.Zero)
            {
                LocalFree(output.PbData);
            }
        }
    }

    public static byte[] Unprotect(byte[] ciphertext)
    {
        ArgumentNullException.ThrowIfNull(ciphertext);
        var input = new DataBlob();
        var output = new DataBlob();

        try
        {
            input.CbData = ciphertext.Length;
            input.PbData = Marshal.AllocHGlobal(ciphertext.Length);
            Marshal.Copy(ciphertext, 0, input.PbData, ciphertext.Length);

            if (!CryptUnprotectData(ref input, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, CryptProtectUiForbidden, out output))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "DPAPI CryptUnprotectData failed.");
            }

            byte[] result = new byte[output.CbData];
            Marshal.Copy(output.PbData, result, 0, output.CbData);
            return result;
        }
        finally
        {
            if (input.PbData != IntPtr.Zero)
            {
                Marshal.FreeHGlobal(input.PbData);
            }

            if (output.PbData != IntPtr.Zero)
            {
                LocalFree(output.PbData);
            }
        }
    }
}

