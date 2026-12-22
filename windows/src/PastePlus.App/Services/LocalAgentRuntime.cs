using System.ComponentModel;
using System.Diagnostics;
using System.Text;
using PastePlus.Core.Agents;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using Path = System.IO.Path;

namespace PastePlus.App.Services;

/// <summary>可以直接向用户显示的 AI 调用错误。</summary>
internal sealed class LocalAgentException(string message) : Exception(message);

/// <summary>用户能选的一个 AI 引擎：本机 CLI 或已配置的模型服务，二选一。</summary>
internal sealed record LocalAgentTarget(AgentDescriptor? Cli, ModelEndpointConfiguration? Endpoint)
{
    public string Id => Cli is { } cli ? LocalAgentProviderId.ForCli(cli.Id) : Endpoint!.Id;
    public string DisplayName => Cli?.DisplayName ?? Endpoint!.Name;
    public bool IsCli => Cli is not null;
    public string Subtitle => Cli is { } cli
        ? L($"本机 CLI · {cli.CliCommandNames.FirstOrDefault() ?? cli.Id}", $"Local CLI · {cli.CliCommandNames.FirstOrDefault() ?? cli.Id}")
        : Endpoint!.ModelIdentifier.Length > 0 ? Endpoint.ModelIdentifier : Endpoint.ProtocolKind == ModelProtocolKind.AnthropicMessages ? "Anthropic" : "OpenAI";
    public bool SupportsVision => Cli is { } cli ? LocalAgentCli.SupportsVision(cli.Id) : Endpoint!.SupportsVision != false;
    public bool SupportsEffort => Cli is { } cli && LocalAgentCli.SupportsEffort(cli.Id);
    /// <summary>截图会离开本机的引擎（CLI 由用户自己登录，走各家自己的条款）。</summary>
    public bool IsRemoteEndpoint => Endpoint is { } endpoint && !(Uri.TryCreate(endpoint.BaseUrl, UriKind.Absolute, out var uri) && ModelEndpointPolicy.IsLoopbackHost(uri.Host));

    /// <summary>设置里保存的默认模型与思考强度；模型服务的模型写在端点配置里，返回 null。</summary>
    public LocalAgentCliPreference? DefaultPreference(AppSettings settings)
    {
        if (Cli is not { } cli) return null;
        var saved = LocalAgentCliPreference.For(cli.Id, settings.LocalAgentCliPreferences);
        return SupportsEffort ? saved : new(saved.AgentId, saved.Model, "");
    }
}

internal sealed record LocalAgentTurnResult(string Text, LocalAgentTiming Timing);

/// <summary>
/// 统一调用本机命令行 Agent 与模型服务（对应 mac LocalAgentRuntime）。
/// Windows 的差别：PATH 取注册表里的最新值，npm 外壳直接还原成 node，提示词走标准输入，结束时连同子进程树一起清理。
/// </summary>
internal static class LocalAgentRuntime
{
    private const int MaximumOutputCharacters = 8 * 1024 * 1024;
    private static readonly TimeSpan DiscoveryLifetime = TimeSpan.FromMinutes(2);
    /// <summary>CLI 宣布完成后留给它写文件、自行退出的时间；之后强制结束滞留进程。</summary>
    private static readonly TimeSpan ExitGrace = TimeSpan.FromSeconds(1.5);

    private static readonly Lock Gate = new();
    private static readonly Dictionary<string, IReadOnlyList<LocalAgentModelOption>> ModelCache = [];
    private static Task<IReadOnlyList<string>>? _installed;
    private static long _installedAt;
    private static string _installedKey = "";

    // ───────────── 查找 ─────────────

    /// <summary>已安装且受支持的 CLI，按推荐顺序。结果缓存两分钟；设置页「重新检测」时强制刷新。</summary>
    public static async Task<IReadOnlyList<AgentDescriptor>> InstalledAsync(AppSettings settings, bool refresh = false)
    {
        var candidates = LocalAgentCli.SupportedIds
            .Select(id => AgentRegistry.Descriptor(id, settings.CustomAgentDescriptors))
            .OfType<AgentDescriptor>().Where(agent => agent.IsEnabled && agent.CliCommandNames.Count > 0).ToArray();
        // 自定义描述可以改命令名，键里带上它们，改完立即重新查找。
        var key = string.Join('|', candidates.Select(agent => agent.Id + "=" + string.Join(',', agent.CliCommandNames)));
        Task<IReadOnlyList<string>> task;
        lock (Gate)
        {
            if (refresh || _installed is null || _installed.IsFaulted || _installedKey != key || Stopwatch.GetElapsedTime(_installedAt) > DiscoveryLifetime)
            {
                _installedKey = key;
                _installedAt = Stopwatch.GetTimestamp();
                _installed = Task.Run<IReadOnlyList<string>>(() =>
                {
                    var directories = SearchDirectories();
                    return [.. candidates.Where(agent => AgentCliLocator.Find(agent.CliCommandNames, directories, File.Exists) is not null).Select(agent => agent.Id)];
                });
            }
            task = _installed;
        }
        var ids = await task.ConfigureAwait(false);
        return [.. candidates.Where(agent => ids.Contains(agent.Id))];
    }

    public static bool IsCliInstalled(AgentDescriptor agent) => AgentCliLocator.Find(agent.CliCommandNames, SearchDirectories(), File.Exists) is not null;

    public static IReadOnlyList<LocalAgentTarget> Targets(AppSettings settings, IReadOnlyList<AgentDescriptor> installed) =>
        [.. installed.Select(agent => new LocalAgentTarget(agent, null)), .. settings.AgentEndpoints.Select(endpoint => new LocalAgentTarget(null, endpoint))];

    /// <summary>默认引擎：设置里选的那个，不可用时退回第一个可用的。</summary>
    public static LocalAgentTarget? DefaultTarget(AppSettings settings, IReadOnlyList<LocalAgentTarget> targets) =>
        targets.FirstOrDefault(target => target.Id == settings.ActiveAgentProviderID) ?? targets.FirstOrDefault();

    private static IReadOnlyList<string> SearchDirectories() => AgentCliLocator.SearchDirectories(
        [Environment.GetEnvironmentVariable("PATH"), RegistryPath(EnvironmentVariableTarget.User), RegistryPath(EnvironmentVariableTarget.Machine)],
        Environment.GetEnvironmentVariable);

    private static string? RegistryPath(EnvironmentVariableTarget target)
    {
        try { return Environment.GetEnvironmentVariable("PATH", target); }
        catch (Exception error) when (error is System.Security.SecurityException or UnauthorizedAccessException or IOException) { return null; }
    }

    // ───────────── 模型列表 ─────────────

    /// <summary>可选模型：Claude 用固定别名，Codex / Antigravity 用各自的命令查询；查不到返回空，界面只留「跟随 CLI 默认」。</summary>
    public static async Task<IReadOnlyList<LocalAgentModelOption>> ModelsAsync(AgentDescriptor agent, bool refresh = false)
    {
        if (agent.Id == "claude-code-cli") return LocalAgentModelCatalog.Claude;
        if (LocalAgentCli.ModelListArguments(agent.Id) is not { } arguments) return [];
        lock (Gate) if (!refresh && ModelCache.TryGetValue(agent.Id, out var cached)) return cached;
        try
        {
            var plan = new LocalAgentLaunchPlan(arguments, "", LocalAgentStreamFormat.PlainText);
            var (text, _) = await ExecuteAsync(agent, plan, Path.GetTempPath(), TimeSpan.FromSeconds(15), null, CancellationToken.None).ConfigureAwait(false);
            var options = agent.Id == "codex-cli" ? LocalAgentModelCatalog.ParseCodex(text) : LocalAgentModelCatalog.ParseAgy(text);
            if (options.Count > 0) lock (Gate) ModelCache[agent.Id] = options;
            return options;
        }
        catch (Exception error)
        {
            Log.Info($"读取 {agent.Id} 模型列表失败：{error.Message}");
            return [];
        }
    }

    /// <summary>首次拿到模型列表且用户没配置过时，写入推荐的轻量模型（目前只有 Antigravity 需要）。</summary>
    public static void ApplySuggestedModel(SettingsService settings, string agentId, IReadOnlyList<LocalAgentModelOption> options)
    {
        if (settings.Current.LocalAgentCliPreferences.Any(item => item.AgentId == agentId)) return;
        if (LocalAgentCliPreference.SuggestedModel(agentId, options) is { } model) SavePreference(settings, new(agentId, model));
    }

    public static void SavePreference(SettingsService settings, LocalAgentCliPreference preference) =>
        settings.Update(current => current with { LocalAgentCliPreferences = LocalAgentCliPreference.Upsert(preference, current.LocalAgentCliPreferences) });

    // ───────────── 执行 ─────────────

    /// <summary>执行一轮请求。<paramref name="onEvent"/> 在后台线程回调。</summary>
    public static async Task<LocalAgentTurnResult> RunAsync(LocalAgentTarget target, LocalAgentTurnRequest request, Action<LocalAgentStreamEvent>? onEvent, CancellationToken cancel)
    {
        var started = Stopwatch.GetTimestamp();
        var timeout = request.Timeout ?? LocalAgentTurnRequest.DefaultTimeout;
        if (target.Endpoint is { } endpoint)
        {
            onEvent?.Invoke(LocalAgentStreamEvent.Status("thinking"));
            var reply = await ModelChatClient.CompleteAsync(endpoint, request.SystemPrompt, request.UserPrompt, request.ImagePng, timeout, cancel).ConfigureAwait(false);
            if (reply.Length == 0) throw new LocalAgentException(L("模型没有返回内容。", "The model returned an empty response."));
            return new(reply, new(Stopwatch.GetElapsedTime(started).TotalSeconds));
        }

        var agent = target.Cli!;
        var directory = Path.Combine(Path.GetTempPath(), "PastePlus", "Agent", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(directory);
        try
        {
            string? image = null;
            if (request.ImagePng is { Length: > 0 } png && LocalAgentCli.SupportsVision(agent.Id))
            {
                image = Path.Combine(directory, "capture.png");
                await File.WriteAllBytesAsync(image, png, cancel).ConfigureAwait(false);
            }
            var plan = LocalAgentCli.Plan(agent.Id, request, directory, image)
                ?? throw new LocalAgentException(L($"暂不支持直接调用 {agent.DisplayName}。", $"Calling {agent.DisplayName} directly is not supported yet."));
            long modelPhase = 0;
            var (text, _) = await ExecuteAsync(agent, plan, directory, timeout, streamEvent =>
            {
                if (streamEvent.MarksModelPhaseStart) Interlocked.CompareExchange(ref modelPhase, Stopwatch.GetTimestamp(), 0);
                onEvent?.Invoke(streamEvent);
            }, cancel).ConfigureAwait(false);
            var ended = Stopwatch.GetTimestamp();
            return new(text, modelPhase == 0
                ? new(Stopwatch.GetElapsedTime(started, ended).TotalSeconds)
                : new(Stopwatch.GetElapsedTime(started, ended).TotalSeconds, Stopwatch.GetElapsedTime(started, modelPhase).TotalSeconds, Stopwatch.GetElapsedTime(modelPhase, ended).TotalSeconds));
        }
        finally
        {
            // 截图是敏感内容，不管成功、失败还是取消都立即删掉。
            _ = Task.Run(() => DeleteDirectoryAsync(directory), CancellationToken.None);
        }
    }

    private static async Task DeleteDirectoryAsync(string directory)
    {
        for (var attempt = 0; attempt < 5; attempt++)
        {
            try { Directory.Delete(directory, recursive: true); return; }
            catch (DirectoryNotFoundException) { return; }
            // 刚被结束的进程可能还占着文件，稍等再删。
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                if (attempt == 4) Log.Warn($"清理 AI 临时目录失败：{error.Message}");
                else await Task.Delay(400).ConfigureAwait(false);
            }
        }
    }

    private static async Task<(string Text, int ExitCode)> ExecuteAsync(AgentDescriptor agent, LocalAgentLaunchPlan plan, string workingDirectory, TimeSpan timeout, Action<LocalAgentStreamEvent>? onEvent, CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        var directories = await Task.Run(SearchDirectories, cancel).ConfigureAwait(false);
        var path = AgentCliLocator.Find(agent.CliCommandNames, directories, File.Exists)
            ?? throw new LocalAgentException(L($"没有找到命令行 Agent「{agent.DisplayName}」，请确认已安装。", $"CLI agent \"{agent.DisplayName}\" was not found. Make sure it is installed."));
        var executable = AgentCliLocator.Resolve(path, directories, File.Exists, ReadShim);

        var info = new ProcessStartInfo
        {
            WorkingDirectory = workingDirectory,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false),
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        if (executable.NeedsCommandShell)
        {
            info.FileName = Path.Combine(Environment.SystemDirectory, "cmd.exe");
            info.Arguments = AgentCliLocator.CommandShellArguments(executable.FileName, plan.Arguments)
                ?? throw new LocalAgentException(L($"{agent.DisplayName} 的安装路径或临时目录含有命令行无法处理的字符。", $"The install path of {agent.DisplayName} or the temp folder contains characters the command line cannot handle."));
        }
        else
        {
            info.FileName = executable.FileName;
            foreach (var argument in executable.PrefixArguments.Concat(plan.Arguments)) info.ArgumentList.Add(argument);
        }
        foreach (var key in LocalAgentCli.StrippedEnvironmentKeys) info.Environment.Remove(key);
        info.Environment["PATH"] = string.Join(';', directories);
        info.Environment["NO_COLOR"] = "1";

        var started = Stopwatch.GetTimestamp();
        using var process = new Process { StartInfo = info };
        try { process.Start(); }
        catch (Win32Exception error)
        {
            throw new LocalAgentException(L($"无法启动 {agent.DisplayName}：{error.Message}", $"Unable to start {agent.DisplayName}: {error.Message}"));
        }

        var output = new OutputCollector(plan.Format, onEvent);
        var readingOutput = Task.Run(() => ReadLinesAsync(process.StandardOutput, output.Accept), CancellationToken.None);
        var readingErrors = Task.Run(() => ReadLinesAsync(process.StandardError, output.AcceptError), CancellationToken.None);
        var writing = Task.Run(() => WriteInputAsync(process, plan.StandardInput), CancellationToken.None);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        deadline.CancelAfter(timeout);
        var outcome = "ok";
        try
        {
            // 等进程退出，或 CLI 在输出里宣布本轮完成。
            var exit = process.WaitForExitAsync(deadline.Token);
            if (await Task.WhenAny(exit, output.Completed).ConfigureAwait(false) == output.Completed)
            {
                try { await process.WaitForExitAsync(CancellationToken.None).WaitAsync(ExitGrace, cancel).ConfigureAwait(false); }
                catch (TimeoutException) { }
            }
            else await exit.ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (cancel.IsCancellationRequested)
        {
            outcome = "canceled";
            throw;
        }
        catch (OperationCanceledException)
        {
            outcome = "timeout";
            if (output.Final is { } late) return (late, 0);
            var tail = output.ErrorTail(240);
            throw new LocalAgentException(L($"{agent.DisplayName} 在 {timeout.TotalSeconds:0} 秒内没有返回结果，已停止。", $"{agent.DisplayName} returned nothing within {timeout.TotalSeconds:0}s and was stopped.")
                + (tail.Length == 0 ? "" : L("最后输出：", " Last output: ") + tail));
        }
        finally
        {
            // 进程树一起结束：npm 外壳、node 和 CLI 自己拉起的子进程都不留下。
            if (!process.HasExited)
            {
                try { process.Kill(entireProcessTree: true); }
                catch (Exception error) when (error is InvalidOperationException or Win32Exception or AggregateException) { Log.Info($"结束 {agent.Id} 进程失败：{error.Message}"); }
            }
            try { await Task.WhenAll(readingOutput, readingErrors, writing).WaitAsync(TimeSpan.FromSeconds(2)).ConfigureAwait(false); }
            catch (Exception error) when (error is TimeoutException or IOException or ObjectDisposedException or InvalidOperationException) { }
            // 只记命令、参数、耗时；提示词、截图和回复内容不进日志。
            Log.Info($"本机 Agent：{Path.GetFileName(path)} {LocalAgentCli.DescribeForLog(plan, workingDirectory)} | {Stopwatch.GetElapsedTime(started).TotalSeconds:0.0}s | {outcome} | 退出码 {(process.HasExited ? process.ExitCode : -1)}");
        }

        var completed = output.Completed.IsCompleted;
        var exitCode = process.HasExited ? process.ExitCode : -1;
        if (!completed && exitCode != 0)
        {
            var detail = output.Error ?? (output.ErrorTail(600) is { Length: > 0 } tail ? tail : output.Raw.Trim());
            if (detail.Length > 600) detail = detail[^600..];
            throw new LocalAgentException(L($"{agent.DisplayName} 执行失败（退出码 {exitCode}）", $"{agent.DisplayName} failed (exit {exitCode})") + (detail.Length == 0 ? "" : L("：", ": ") + detail));
        }
        if (plan.LastMessageFile is { } file && File.Exists(file))
        {
            try
            {
                if ((await File.ReadAllTextAsync(file, CancellationToken.None).ConfigureAwait(false)).Trim() is { Length: > 0 } message) return (message, exitCode);
            }
            catch (IOException) { }
        }
        if (plan.Format == LocalAgentStreamFormat.PlainText && output.Raw.Trim() is { Length: > 0 } raw) return (raw, exitCode);
        if (output.Final is { Length: > 0 } final) return (final, exitCode);
        if (output.Error is { } reported) throw new LocalAgentException(L($"{agent.DisplayName} 返回错误：{reported}", $"{agent.DisplayName} reported an error: {reported}"));
        if (output.Streamed.Trim() is { Length: > 0 } streamed) return (streamed, exitCode);
        throw new LocalAgentException(L($"{agent.DisplayName} 没有返回内容。", $"{agent.DisplayName} returned an empty response."));
    }

    private static string? ReadShim(string path)
    {
        try { return new FileInfo(path).Length > 64 * 1024 ? null : File.ReadAllText(path); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    private static async Task WriteInputAsync(Process process, string text)
    {
        try
        {
            await process.StandardInput.WriteAsync(text).ConfigureAwait(false);
            process.StandardInput.Close();
        }
        // CLI 提前退出（未登录、参数错误）时管道会断开，真正的原因在它的错误输出里。
        catch (Exception error) when (error is IOException or ObjectDisposedException or InvalidOperationException) { }
    }

    private static async Task ReadLinesAsync(StreamReader reader, Action<string> accept)
    {
        while (await reader.ReadLineAsync().ConfigureAwait(false) is { } line) accept(line);
    }

    private sealed class OutputCollector(LocalAgentStreamFormat format, Action<LocalAgentStreamEvent>? onEvent)
    {
        private readonly Lock _gate = new();
        private readonly StringBuilder _raw = new();
        private readonly StringBuilder _errors = new();
        private readonly StringBuilder _streamed = new();
        private readonly TaskCompletionSource _completed = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private string? _final;
        private string? _error;

        public Task Completed => _completed.Task;
        public string? Final { get { lock (_gate) return _final; } }
        public string? Error { get { lock (_gate) return _error; } }
        public string Raw { get { lock (_gate) return _raw.ToString(); } }
        public string Streamed { get { lock (_gate) return _streamed.ToString(); } }

        public void Accept(string line)
        {
            var events = LocalAgentStreamParser.ParseLine(line, format);
            lock (_gate)
            {
                if (_raw.Length + line.Length < MaximumOutputCharacters) _raw.Append(line).Append('\n');
                foreach (var item in events)
                {
                    switch (item.Kind)
                    {
                        case LocalAgentEventKind.TextDelta when _streamed.Length < MaximumOutputCharacters: _streamed.Append(item.Text); break;
                        case LocalAgentEventKind.TextSnapshot: _streamed.Clear().Append(item.Text); break;
                        case LocalAgentEventKind.FinalText: _final = item.Text; break;
                        case LocalAgentEventKind.Error: _error = item.Text; break;
                    }
                }
            }
            foreach (var item in events)
            {
                onEvent?.Invoke(item);
                if (item.Kind == LocalAgentEventKind.Completed) _completed.TrySetResult();
            }
        }

        public void AcceptError(string line)
        {
            lock (_gate)
            {
                _errors.Append(line.Trim()).Append(' ');
                if (_errors.Length > 8192) _errors.Remove(0, _errors.Length - 4096);
            }
        }

        public string ErrorTail(int length)
        {
            lock (_gate)
            {
                var text = _errors.ToString().Trim();
                return text.Length <= length ? text : text[^length..];
            }
        }
    }
}
