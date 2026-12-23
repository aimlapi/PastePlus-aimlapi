using System.Threading.Channels;

namespace PastePlus.Sync;

/// <summary>
/// 串行队列：一次只做一件事，先到先做。引擎的全部状态都只在同一条队列上读写，网络回调也投递到这里，
/// 所以不需要锁，也没有先后不定的问题。
/// </summary>
internal sealed class SyncQueue
{
    private readonly Channel<Action> _work = Channel.CreateUnbounded<Action>(new() { SingleReader = true });
    private readonly Action<Exception> _onError;

    /// <param name="onError">某件事抛了异常时调用。队列本身不会停。</param>
    public SyncQueue(Action<Exception> onError)
    {
        _onError = onError;
        _ = Task.Run(RunAsync);
    }

    private async Task RunAsync()
    {
        await foreach (var action in _work.Reader.ReadAllAsync().ConfigureAwait(false))
        {
            try
            {
                action();
            }
            catch (Exception error)
            {
                _onError(error);
            }
        }
    }

    public void Post(Action action) => _work.Writer.TryWrite(action);

    /// <summary>过一会儿再做。取消要在队列上调用，取消之后一定不会再执行。</summary>
    public SyncDelayedAction PostDelayed(double seconds, Action action) => new(this, seconds, action);

    public Task<T> InvokeAsync<T>(Func<T> action)
    {
        var done = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        Post(() =>
        {
            try
            {
                done.SetResult(action());
            }
            catch (Exception error)
            {
                done.SetException(error);
            }
        });
        return done.Task;
    }

    /// <summary>等前面的事都做完，执行，并等它结束。不能在队列自己身上调用，会互相等待。</summary>
    public T Invoke<T>(Func<T> action) => InvokeAsync(action).GetAwaiter().GetResult();
}

internal sealed class SyncDelayedAction
{
    private readonly SyncQueue _queue;
    private readonly Action _action;
    private readonly Timer _timer;
    private bool _isCancelled;

    public SyncDelayedAction(SyncQueue queue, double seconds, Action action)
    {
        (_queue, _action) = (queue, action);
        // 先建好再启动，回调里才一定能用到 _timer。
        _timer = new Timer(static state => ((SyncDelayedAction)state!).Fire(), this, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        _timer.Change(TimeSpan.FromSeconds(Math.Max(0, seconds)), Timeout.InfiniteTimeSpan);
    }

    private void Fire()
    {
        _timer.Dispose();
        _queue.Post(() =>
        {
            if (!_isCancelled) _action();
        });
    }

    public void Cancel()
    {
        _isCancelled = true;
        _timer.Dispose();
    }
}
