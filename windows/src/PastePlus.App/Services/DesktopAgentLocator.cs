using System.Diagnostics;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Services;
using Windows.ApplicationModel;
using Windows.Management.Deployment;
using Path = System.IO.Path;

namespace PastePlus.App.Services;

/// <summary>
/// 判断桌面 AI 应用是否已安装并负责打开它。Windows 没有 Bundle ID，按这几种来源查找：
/// 用户指定的 exe、正在运行的进程、开始菜单快捷方式（普通安装包），以及商店 / MSIX 应用。
/// </summary>
internal static class DesktopAgentLocator
{
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(2);
    private static readonly Lock Gate = new();
    private static Task<Inventory>? _inventory;
    private static long _inventoryAt;

    private sealed record Inventory(IReadOnlyDictionary<string, string> Shortcuts, IReadOnlyDictionary<string, Package> Packages);

    /// <summary>已安装的外发目标 ID（桌面应用与 CLI）。</summary>
    public static async Task<IReadOnlySet<string>> InstalledIdsAsync(IReadOnlyList<AgentDescriptor> agents)
    {
        var inventory = await InventoryAsync().ConfigureAwait(false);
        return await Task.Run(() => agents.Where(agent =>
            agent.CliCommandNames.Count > 0 && LocalAgentRuntime.IsCliInstalled(agent)
            || agent.WindowsExecutableHints.Any(hint => IsExecutablePath(hint) ? File.Exists(hint) : IsRunning(hint))
            || Names(agent).Any(name => inventory.Shortcuts.ContainsKey(name) || inventory.Packages.ContainsKey(name))).Select(agent => agent.Id).ToHashSet(StringComparer.Ordinal)).ConfigureAwait(false);
    }

    /// <summary>打开应用；没找到安装返回 false。</summary>
    public static async Task<bool> LaunchAsync(AgentDescriptor agent)
    {
        try
        {
            if (agent.WindowsExecutableHints.FirstOrDefault(hint => IsExecutablePath(hint) && File.Exists(hint)) is { } executable) return Start(executable);
            var inventory = await InventoryAsync().ConfigureAwait(false);
            foreach (var name in Names(agent))
            {
                if (inventory.Shortcuts.TryGetValue(name, out var shortcut) && File.Exists(shortcut)) return Start(shortcut);
                if (!inventory.Packages.TryGetValue(name, out var package)) continue;
                var entries = await package.GetAppListEntriesAsync();
                if (entries.Count > 0) return await entries[0].LaunchAsync();
            }
        }
        catch (Exception error) { Log.Warn($"打开 {agent.Id} 失败：{error.Message}"); }
        return false;
    }

    internal static bool IsExecutablePath(string hint) => hint.Contains('\\') && hint.EndsWith(".exe", StringComparison.OrdinalIgnoreCase);

    private static bool Start(string path)
    {
        using var process = Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
        return true;
    }

    /// <summary>「豆包 / Doubao」这类双语名称拆开匹配，再加上可执行文件名。</summary>
    private static IEnumerable<string> Names(AgentDescriptor agent) => agent.DisplayName.Split('/', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries)
        .Concat(agent.WindowsExecutableHints.Select(Path.GetFileNameWithoutExtension).OfType<string>()).Where(name => name.Length > 0 && agent.WindowsExecutableHints.Count > 0);

    private static bool IsRunning(string hint)
    {
        var processes = Process.GetProcessesByName(Path.GetFileNameWithoutExtension(hint));
        foreach (var process in processes) process.Dispose();
        return processes.Length > 0;
    }

    private static Task<Inventory> InventoryAsync()
    {
        lock (Gate)
        {
            if (_inventory is null || Stopwatch.GetElapsedTime(_inventoryAt) > Lifetime)
            {
                _inventoryAt = Stopwatch.GetTimestamp();
                _inventory = Task.Run(Scan);
            }
            return _inventory;
        }
    }

    private static Inventory Scan()
    {
        var shortcuts = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var options = new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true, MaxRecursionDepth = 4 };
        foreach (var folder in new[] { Environment.SpecialFolder.Programs, Environment.SpecialFolder.CommonPrograms })
        {
            try
            {
                var root = Environment.GetFolderPath(folder);
                if (root.Length == 0 || !Directory.Exists(root)) continue;
                foreach (var file in Directory.EnumerateFiles(root, "*.lnk", options)) shortcuts.TryAdd(Path.GetFileNameWithoutExtension(file), file);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { Log.Info($"读取开始菜单失败：{error.Message}"); }
        }
        var packages = new Dictionary<string, Package>(StringComparer.OrdinalIgnoreCase);
        try
        {
            // 空字符串表示当前用户，不需要管理员权限。
            foreach (var package in new PackageManager().FindPackagesForUser(""))
            {
                try
                {
                    if (package.IsFramework || package.IsResourcePackage || package.SignatureKind == PackageSignatureKind.System) continue;
                    if (package.DisplayName is { Length: > 0 } name) packages.TryAdd(name, package);
                }
                catch (Exception) { } // 正在更新或已损坏的包读取名称会失败，跳过即可
            }
        }
        catch (Exception error) { Log.Info($"读取商店应用失败：{error.Message}"); }
        return new(shortcuts, packages);
    }
}
