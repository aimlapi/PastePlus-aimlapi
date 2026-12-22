using System.Diagnostics;
using System.IO.Pipes;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using PastePlus.Core.Diagnostics;

namespace PastePlus.Native.Lifecycle;

/// <summary>
/// 保证同一用户只运行一个 PastePlus。第二个实例启动时通过命名管道通知第一个实例，然后自己退出。
/// </summary>
public sealed class SingleInstance : IDisposable
{
    private static readonly string Name = ScopedName("PastePlus_SingleInstance");
    private readonly Mutex _mutex;
    private readonly CancellationTokenSource _shutdown = new();
    private bool _disposed;

    private SingleInstance(Mutex mutex) => _mutex = mutex;

    /// <summary>按登录会话和用户区分的名称：同一台电脑的不同用户、远程桌面会话互不影响。</summary>
    public static string ScopedName(string prefix)
    {
        var sessionId = Process.GetCurrentProcess().SessionId;
        string identity;
        try { identity = WindowsIdentity.GetCurrent().User?.Value ?? Environment.UserName; }
        catch { identity = Environment.UserName; }
        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(identity)))[..16];
        return $"{prefix}_{sessionId}_{hash}";
    }

    /// <summary>
    /// 其他实例请求唤起时触发（在后台线程）。参数为 null 表示打开历史面板；
    /// 否则是第二个实例带来的命令，例如 <c>settings:录屏</c>（打开设置的某一页）。
    /// </summary>
    public event EventHandler<string?>? Activated;

    /// <summary>当前用户的 PastePlus 是否已在运行（只查看，不占用）。</summary>
    public static bool IsRunning()
    {
        try
        {
            if (!Mutex.TryOpenExisting($@"Local\{Name}", out var existing)) return false;
            existing.Dispose();
            return true;
        }
        catch (UnauthorizedAccessException) { return true; }
    }

    /// <summary>成功成为唯一实例时返回对象；已有实例在运行时把 <paramref name="command"/> 交给它并返回 null。</summary>
    public static SingleInstance? TryAcquire(string? command = null)
    {
        Mutex mutex;
        bool createdNew;
        try
        {
            mutex = new Mutex(initiallyOwned: true, $@"Local\{Name}", out createdNew);
        }
        catch (UnauthorizedAccessException)
        {
            // 已有更高权限（如管理员）实例持有同名互斥体：尝试通知它后安静退出，避免未捕获异常触发 Native AOT 快速失败。
            NotifyRunningInstance(command);
            return null;
        }
        if (createdNew)
        {
            var instance = new SingleInstance(mutex);
            _ = instance.ListenAsync();
            return instance;
        }

        mutex.Dispose();
        NotifyRunningInstance(command);
        return null;
    }

    /// <summary>协议：1 = 打开历史面板（旧版本也只发这一个字节）；2 + UTF-8 文本 = 命令。</summary>
    private static void NotifyRunningInstance(string? command)
    {
        try
        {
            // CurrentUserOnly：只连接当前用户创建的管道，其他用户抢先创建的同名管道不会被当成已运行的实例。
            using var client = new NamedPipeClientStream(".", Name, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            client.Connect(TimeSpan.FromSeconds(1));
            if (command is null) client.WriteByte(1);
            else
            {
                var text = Encoding.UTF8.GetBytes(command.Length > 120 ? command[..120] : command);
                client.Write([2, .. text]);
            }
        }
        catch (Exception error) when (error is TimeoutException or IOException or UnauthorizedAccessException)
        {
            // 已有实例可能正在退出或权限不匹配，忽略即可。
        }
    }

    private async Task ListenAsync()
    {
        var token = _shutdown.Token;
        while (!token.IsCancellationRequested)
        {
            try
            {
                // 命名管道在整台机器可见；CurrentUserOnly 限制只有当前用户能连接，其他用户无法反复唤起面板。
                await using var server = new NamedPipeServerStream(Name, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await server.WaitForConnectionAsync(token);
                using var readTimeout = CancellationTokenSource.CreateLinkedTokenSource(token);
                readTimeout.CancelAfter(TimeSpan.FromSeconds(2));
                var buffer = new byte[512];
                var length = 0;
                int read;
                while (length < buffer.Length && (read = await server.ReadAsync(buffer.AsMemory(length), readTimeout.Token)) > 0) length += read;
                var command = length > 1 && buffer[0] == 2 ? Encoding.UTF8.GetString(buffer, 1, length - 1) : null;
                try
                {
                    Activated?.Invoke(this, command);
                }
                catch (Exception error)
                {
                    Log.Error("处理单实例激活事件失败", error);
                }
            }
            catch (OperationCanceledException) when (token.IsCancellationRequested)
            {
                return;
            }
            catch (OperationCanceledException)
            {
                // 单个连接读取超时，丢弃后继续监听。
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                try { await Task.Delay(500, token); }
                catch (OperationCanceledException) { return; }
            }
        }
    }

    /// <summary>可以重复调用：换数据位置重启前会提前释放，让新进程拿到单实例锁。</summary>
    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _shutdown.Cancel();
        _shutdown.Dispose();
        try { _mutex.ReleaseMutex(); } catch (ApplicationException) { }
        _mutex.Dispose();
    }
}
