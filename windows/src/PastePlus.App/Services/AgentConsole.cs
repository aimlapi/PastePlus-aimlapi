using System.Diagnostics;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using PastePlus.Core.Agents;
using PastePlus.Native.Lifecycle;
using PastePlus.Native.Processes;
using Path = System.IO.Path;

namespace PastePlus.App.Services;

/// <summary>
/// <c>PastePlus.exe cli …</c> 与 <c>PastePlus.exe mcp</c>：在启动界面之前处理，不创建窗口、不占单实例锁。
/// 复用主程序而不另带一个命令行程序，安装包不增大，更新时也不会出现两边版本不一致。
/// </summary>
internal static class AgentConsole
{
    private const string DisabledMessage = "PastePlus is running, but its local service is off. Turn it on in PastePlus Settings > AI & Agents > Advanced.";

    public static bool Handles(string[] args) => args is ["cli" or "mcp", ..];

    public static int Run(string[] args) => Task.Run(() => args[0] == "mcp" ? ServeMcpAsync() : RunCommandAsync(args[1..])).GetAwaiter().GetResult();

    private static async Task<int> RunCommandAsync(string[] args)
    {
        var json = args.Contains("--json");
        try
        {
            if (args is ["mcp"]) return await ServeMcpAsync();
            var command = AgentCommandLine.Parse(args, AppInfo.Version);
            if (command.Tool is not { } tool)
            {
                ConsoleOutput.WriteLine(command.Message);
                return 0;
            }
            using var timeout = new CancellationTokenSource(command.Timeout);
            var result = await CallAsync(tool, command.Arguments, command.Launch, timeout.Token);
            ConsoleOutput.WriteLine(command.Json ? AgentPipeProtocol.Render(result) : AgentCommandLine.Format(tool, result));
            return 0;
        }
        catch (Exception error)
        {
            var message = error is OperationCanceledException ? "Timed out waiting for PastePlus." : error.Message;
            if (json) ConsoleOutput.WriteLine(AgentPipeProtocol.Failure(message));
            else ConsoleOutput.WriteLine($"pasteplus: {message}", error: true);
            return error is AgentUsageException ? 2 : 1;
        }
    }

    private static async Task<int> ServeMcpAsync()
    {
        using var input = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
        await using var output = Console.OpenStandardOutput();
        var server = new AgentMcpServer(AppInfo.Version, async (tool, arguments, cancel) =>
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancel);
            timeout.CancelAfter(TimeSpan.FromSeconds(60));
            try { return await CallAsync(tool, arguments, launch: true, timeout.Token); }
            catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { throw new AgentCallException("Timed out waiting for PastePlus."); }
        });
        // 客户端关闭标准输入就是要求退出。
        while (await input.ReadLineAsync() is { } line)
        {
            if (await server.HandleAsync(line, CancellationToken.None) is not { } reply) continue;
            await output.WriteAsync(Encoding.UTF8.GetBytes(reply + "\n"));
            await output.FlushAsync();
        }
        return 0;
    }

    private static async Task<JsonObject> CallAsync(string tool, JsonObject arguments, bool launch, CancellationToken cancel)
    {
        AgentInboundTools.ResolvePaths(arguments, path => Path.GetFullPath(path.StartsWith("~\\", StringComparison.Ordinal) || path.StartsWith("~/", StringComparison.Ordinal)
            ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), path[2..]) : path));
        await using var pipe = await ConnectAsync(launch, cancel);
        await AgentPipeProtocol.WriteLineAsync(pipe, AgentPipeProtocol.Request(tool, arguments), cancel);
        return AgentPipeProtocol.ParseResponse(await AgentPipeProtocol.ReadLineAsync(pipe, cancel));
    }

    /// <summary>
    /// 连上常驻的 PastePlus；没运行就安静地启动它（回到托盘，不弹面板）。
    /// 已经在运行却连不上，多半是接口没打开：留几秒给它启动，之后直接说明怎么打开。
    /// </summary>
    private static async Task<NamedPipeClientStream> ConnectAsync(bool launch, CancellationToken cancel)
    {
        var started = Stopwatch.StartNew();
        var launched = false;
        var seenRunning = TimeSpan.MaxValue;
        while (true)
        {
            var pipe = new NamedPipeClientStream(".", AgentInboundHost.PipeName, PipeDirection.InOut, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            try
            {
                await pipe.ConnectAsync(400, cancel);
                return pipe;
            }
            catch (TimeoutException) { await pipe.DisposeAsync(); }
            catch (UnauthorizedAccessException)
            {
                await pipe.DisposeAsync();
                throw new AgentCallException("PastePlus is running with different privileges. Run both as administrator, or neither.");
            }
            catch
            {
                await pipe.DisposeAsync();
                throw;
            }
            if (SingleInstance.IsRunning())
            {
                if (seenRunning == TimeSpan.MaxValue) seenRunning = started.Elapsed;
                if (started.Elapsed - seenRunning > TimeSpan.FromSeconds(launched ? 8 : 1.5)) throw new AgentCallException(DisabledMessage);
            }
            else if (!launch) throw new AgentCallException("PastePlus is not running.");
            else if (!launched)
            {
                launched = true;
                using var process = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "--autostart") { UseShellExecute = true });
            }
            else if (started.Elapsed > TimeSpan.FromSeconds(20)) throw new AgentCallException("PastePlus did not start.");
            await Task.Delay(200, cancel);
        }
    }
}

/// <summary>安装终端命令：在用户目录放一个 pasteplus.cmd，并把该目录加入当前用户的 PATH；不需要管理员权限。</summary>
internal static class AgentShimInstaller
{
    public enum State { Missing, Installed, Outdated }

    private static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PastePlusCli");

    public static string ShimPath => Path.Combine(Folder, "pasteplus.cmd");

    private static string? Expected => AgentShim.Content(Environment.ProcessPath!, Environment.GetEnvironmentVariable);

    public static State Current()
    {
        try
        {
            if (!File.Exists(ShimPath)) return State.Missing;
            return File.ReadAllText(ShimPath) == Expected && UserPath.Contains(Folder) ? State.Installed : State.Outdated;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Security.SecurityException) { return State.Outdated; }
    }

    public static void Install()
    {
        var content = Expected ?? throw new InvalidOperationException(L("PastePlus 的安装路径含有终端命令无法处理的字符，请改用下方的 MCP 配置。", "The PastePlus install path contains characters the terminal command cannot handle. Use the MCP configuration below instead."));
        Directory.CreateDirectory(Folder);
        File.WriteAllText(ShimPath, content, Encoding.ASCII);
        UserPath.Add(Folder);
    }

    public static void Remove()
    {
        UserPath.Remove(Folder);
        if (File.Exists(ShimPath)) File.Delete(ShimPath);
        if (Directory.Exists(Folder) && !Directory.EnumerateFileSystemEntries(Folder).Any()) Directory.Delete(Folder);
    }
}
