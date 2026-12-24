using Microsoft.Win32;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;

namespace PastePlus.App;

/// <summary>
/// 用户数据目录，默认 %LOCALAPPDATA%\PastePlusData\，可以在安装程序或设置里换到其他盘（记在 HKCU\Software\PastePlus）。
/// 刻意不放在程序安装目录下：那个目录由 Velopack 管理，卸载和更新时会被整个替换。
/// </summary>
public sealed class AppPaths
{
    public AppPaths(string root)
    {
        Root = root;
        Directory.CreateDirectory(root);
    }

    public static string DefaultRoot => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), FolderLocations.DataFolderName);

    /// <summary>启动时由 <see cref="Load"/> 确定，之后整个进程不变。</summary>
    public static AppPaths Default { get; private set; } = null!;

    public string Root { get; }
    public string Database => Path.Combine(Root, FolderLocations.DatabaseFileName);
    public string Images => Path.Combine(Root, "Images");
    public string Pins => Path.Combine(Root, PastePlus.Core.Presentation.PinPersistence.PinsFolderName);
    public string Logs => Path.Combine(Root, "Logs");
    /// <summary>跨设备同步的名单、密钥和收到的文件。</summary>
    public string Sync => Path.Combine(Root, "Sync");
    public string LastVersionFile => Path.Combine(Root, "last-version.txt");

    /// <summary>
    /// 读取数据位置；设置里选过新位置时，先把数据移过去（此时数据库还没打开）。
    /// 返回需要告诉用户的结果（移动成功或失败），没有则为 null；<c>MovedFrom</c> 是移动之前的位置。
    /// </summary>
    public static (AppPaths Paths, string? Notice, Exception? MoveError, string? MovedFrom) Load()
    {
        var current = ReadSetting(FolderLocations.DataDirectoryValue) is { Length: > 0 } configured ? configured : DefaultRoot;
        string? notice = null;
        Exception? moveError = null;
        string? movedFrom = null;
        if (ReadSetting(FolderLocations.PendingDataDirectoryValue) is { Length: > 0 } pending)
        {
            // 先清掉待办标记：移动失败也只尝试一次，不会每次启动都卡在同一个错误上。
            WriteSetting(FolderLocations.PendingDataDirectoryValue, null);
            try
            {
                FolderLocations.MoveContents(current, pending);
                WriteDataDirectory(pending);
                (movedFrom, current) = (current, pending);
                notice = L($"数据已移动到 {pending}", $"Data moved to {pending}");
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
            {
                moveError = error;
                notice = L($"数据位置没有更改：{error.Message}", $"Data location unchanged: {error.Message}");
            }
        }

        try
        {
            Default = new AppPaths(current);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            throw new IOException(L(
                $"无法访问数据位置 {current}（{error.Message}）。如果它在移动硬盘上，请先连接该硬盘。",
                $"Cannot access data folder {current} ({error.Message}). If it is on an external drive, connect the drive first."), error);
        }
        return (Default, notice, moveError, movedFrom);
    }

    /// <summary>设置里选好新位置后调用；真正的移动在下次启动、打开数据库之前进行。</summary>
    public static void RequestMove(string target) => WriteSetting(FolderLocations.PendingDataDirectoryValue, target);

    private static void WriteDataDirectory(string root) =>
        WriteSetting(FolderLocations.DataDirectoryValue, FolderLocations.SamePath(root, DefaultRoot) ? null : root);

    private static string? ReadSetting(string name)
    {
        using var key = Registry.CurrentUser.OpenSubKey(FolderLocations.RegistryKey);
        return key?.GetValue(name) as string;
    }

    private static void WriteSetting(string name, string? value)
    {
        using var key = Registry.CurrentUser.CreateSubKey(FolderLocations.RegistryKey);
        if (value is null) key.DeleteValue(name, throwOnMissingValue: false);
        else key.SetValue(name, value, RegistryValueKind.String);
    }
}

/// <summary>用户保存与导出目录（图片/下载、录屏），统一处理系统「下载」回落与提示文案。</summary>
internal static class ExportPaths
{
    public static string SystemDownloads()
    {
        try
        {
            var downloads = Windows.Storage.UserDataPaths.GetDefault().Downloads;
            if (!string.IsNullOrWhiteSpace(downloads)) return downloads;
        }
        catch (Exception error)
        {
            Log.Warn($"读取系统下载目录失败，改用默认路径：{error.Message}");
        }
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
    }

    public static string ResolveExportDirectory(AppSettings settings) =>
        ExportDirectory.Resolve(settings.ExportDirectoryPath, SystemDownloads());

    public static string ResolveRecordingDirectory(RecordingPreferences preferences) =>
        ExportDirectory.Resolve(preferences.Directory, SystemDownloads());

    public static string SavedNotice(string resolvedDirectory)
    {
        var downloads = SystemDownloads();
        if (ExportDirectory.IsDefault(resolvedDirectory, downloads))
            return L("已保存到下载文件夹", "Saved to Downloads");
        var folder = ExportDirectory.DisplayFolderName(resolvedDirectory);
        return L($"已保存到「{folder}」", $"Saved to \"{folder}\"");
    }
}
