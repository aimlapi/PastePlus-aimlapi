using System.Runtime.InteropServices;
using System.Security.Cryptography;
using PastePlus.Core.Diagnostics;
using PastePlus.Sync;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Security.Cryptography;

namespace PastePlus.Native.Sync;

/// <summary>同步用的设备密钥和空间密钥。加密后存成文件（DPAPI），只有这台电脑上的当前用户解得开。</summary>
/// <remarks>不用凭据管理器：它一条最多放 2560 字节，装不下还要保留 30 天的旧钥匙。</remarks>
public sealed unsafe class ProtectedSecretStore(string file) : ISyncSecretStore
{
    private const uint InvalidData = 13; // ERROR_INVALID_DATA：文件坏了
    private const uint InvalidParameter = 87; // ERROR_INVALID_PARAMETER：也是文件坏了，坏在哪里决定系统返回哪一个
    private const uint BadKey = 0x80090003; // NTE_BAD_KEY
    private const uint BadData = 0x80090005; // NTE_BAD_DATA
    private const uint BadKeyState = 0x8009000B; // NTE_BAD_KEY_STATE：换了电脑或用户

    public byte[]? Read()
    {
        if (!File.Exists(file)) return null;
        if (Transform(File.ReadAllBytes(file), isProtecting: false, out var error) is { } data) return data;
        // 再也解不开的，当作没有保存过。其他错误可能只是一时的，不能因此换掉这台设备的身份。
        if (error is not (InvalidData or InvalidParameter or BadKey or BadData or BadKeyState)) throw Failure(error);
        Log.Warn($"同步：密钥文件解不开（0x{error:X}），重新生成");
        return null;
    }

    public void Write(byte[] data)
    {
        var encrypted = Transform(data, isProtecting: true, out var error) ?? throw Failure(error);
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        // 先写到旁边再替换，写到一半断电也不会留下残缺的文件。
        var temporary = file + ".new";
        File.WriteAllBytes(temporary, encrypted);
        File.Move(temporary, file, overwrite: true);
    }

    private static IOException Failure(uint error) =>
        new(L($"系统无法加密或解开同步密钥（0x{error:X}）", $"Windows couldn’t protect the sync keys (0x{error:X})"));

    private static byte[]? Transform(byte[] data, bool isProtecting, out uint error)
    {
        // 空文件没有地址可以给系统。
        error = InvalidData;
        if (data.Length == 0) return null;
        fixed (byte* start = data)
        {
            var input = new CRYPT_INTEGER_BLOB { cbData = (uint)data.Length, pbData = start };
            CRYPT_INTEGER_BLOB output;
            var isDone = isProtecting
                ? PInvoke.CryptProtectData(&input, null, null, null, null, PInvoke.CRYPTPROTECT_UI_FORBIDDEN, &output)
                : PInvoke.CryptUnprotectData(&input, null, null, null, null, PInvoke.CRYPTPROTECT_UI_FORBIDDEN, &output);
            error = isDone ? 0 : (uint)Marshal.GetLastPInvokeError();
            if (!isDone) return null;
            var result = new Span<byte>(output.pbData, (int)output.cbData);
            try
            {
                return result.ToArray();
            }
            finally
            {
                CryptographicOperations.ZeroMemory(result);
                PInvoke.LocalFree(new HLOCAL(output.pbData));
            }
        }
    }
}
