using System.Collections.Concurrent;
using System.Net;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using PastePlus.Core.Diagnostics;
using PastePlus.Sync;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.NetworkManagement.Dns;

namespace PastePlus.Native.Sync;

/// <summary>用系统自带的 DNS-SD 接口（Windows 10 起）在局域网里广播和寻找 PastePlus。</summary>
/// <remarks>
/// 整个类都围着系统接口的这几个特点写：
/// <list type="bullet">
/// <item>只通知新出现的名字，不通知谁离开了；地址和内容要再逐个解析。</item>
/// <item>取消之后还会再回调一次，状态是 ERROR_CANCELLED。</item>
/// <item>没有说明请求的内存要保留多久。每次操作自带一块固定住的内存，最后一次回调之后才交给垃圾回收。</item>
/// <item>回调在系统的线程上，可能和取消同时发生。所以交给系统的是编号，不是指针，过时的编号查不到就不理会；
/// 调用系统接口时也不能拿着锁。</item>
/// </list>
/// </remarks>
public sealed unsafe class DnsServiceDiscovery : ISyncDiscovery
{
    private const string Domain = SyncProtocol.ServiceType + ".local";
    private const uint RequestVersion = 1;
    private const int MaximumFound = 64;
    private const int MaximumMisses = 5;
    private static readonly TimeSpan ResolveTimeout = TimeSpan.FromSeconds(2);
    /// <summary>名字每小时至少换一次，这么久没有再听到的早就不用了。</summary>
    private static readonly TimeSpan Lifetime = TimeSpan.FromHours(3);

    /// <summary>听到过的一个名字。</summary>
    private sealed class Found(string name)
    {
        public string Name { get; } = name;
        /// <summary>还没解析出来，或者已经离开了，就是 null。</summary>
        public SyncService? Service { get; set; }
        public bool IsResolving { get; set; }
        /// <summary>连续几次没有解析出来。</summary>
        public int Misses { get; set; }
        public long HeardAt { get; set; }
    }

    private readonly Lock _lock = new();
    private readonly Dictionary<string, Found> _found = new(StringComparer.Ordinal);
    private Action<IReadOnlyList<SyncService>>? _onChange;
    private Browsing? _browsing;
    private Registration? _registration;

    // ───────────── 广播 ─────────────

    public void Advertise(string name, ushort port, IReadOnlyDictionary<string, string> text)
    {
        StopAdvertising();
        _registration = new Registration(name, port, text);
        _registration.Start();
    }

    public void StopAdvertising()
    {
        _registration?.Stop();
        _registration = null;
    }

    // ───────────── 寻找 ─────────────

    public void Browse(Action<IReadOnlyList<SyncService>> onChange)
    {
        StopBrowsing();
        var browsing = new Browsing(this);
        lock (_lock) (_browsing, _onChange) = (browsing, onChange);
        browsing.Start();
    }

    public void StopBrowsing()
    {
        Browsing? browsing;
        lock (_lock)
        {
            browsing = _browsing;
            (_browsing, _onChange) = (null, null);
            _found.Clear();
        }
        browsing?.Cancel();
    }

    public void Confirm()
    {
        List<Found> all;
        lock (_lock) all = [.. _found.Values];
        foreach (var found in all) Resolve(found);
    }

    private void DidHear(Browsing browsing, string name)
    {
        Found? found;
        lock (_lock)
        {
            if (_browsing != browsing) return;
            var now = Environment.TickCount64;
            if (!_found.TryGetValue(name, out found))
            {
                var expired = now - (long)Lifetime.TotalMilliseconds;
                foreach (var old in _found.Values.Where(item => item.HeardAt < expired).ToList()) _found.Remove(old.Name);
                if (_found.Count >= MaximumFound) return;
                _found[name] = found = new Found(name);
            }
            found.HeardAt = now;
            if (found.Service is not null) return;
            found.Misses = 0;
        }
        Resolve(found);
    }

    private void Resolve(Found found)
    {
        lock (_lock)
        {
            if (found.IsResolving || _found.GetValueOrDefault(found.Name) != found) return;
            found.IsResolving = true;
        }
        new Resolving(this, found).Start();
    }

    private void DidResolve(Found found, SyncService? service)
    {
        TimeSpan retry;
        lock (_lock)
        {
            found.IsResolving = false;
            if (_found.GetValueOrDefault(found.Name) != found) return;
            found.Misses = service is null ? found.Misses + 1 : 0;
            // 无线网络上偶尔会丢一次，连着两次没有回音才算离开了。
            if (service is not null || found.Misses >= 2)
            {
                var hasChanged = (found.Service is null) != (service is null);
                found.Service = service;
                // 拿着锁通知，先后顺序才不会乱。对方只是把名单放进自己的队列。
                if (hasChanged) _onChange?.Invoke([.. _found.Values.Select(item => item.Service).OfType<SyncService>()]);
            }
            if (service is not null || found.Misses >= MaximumMisses) return;
            retry = TimeSpan.FromSeconds(found.Misses);
        }
        _ = Task.Delay(retry).ContinueWith(_ => Resolve(found), TaskScheduler.Default);
    }

    // ───────────── 系统调用 ─────────────

    /// <summary>一次进行中的系统调用。</summary>
    private abstract class Operation
    {
        private static readonly ConcurrentDictionary<nint, Operation> Running = new();
        private static long _lastId;

        private readonly nint _id = (nint)Interlocked.Increment(ref _lastId);

        protected void* Context => (void*)_id;

        /// <summary>系统还可能回调。登记着的操作不会被垃圾回收，它的内存也就一直有效。</summary>
        protected void Enter() => Running[_id] = this;

        protected void Leave() => Running.TryRemove(_id, out _);

        public static T? Find<T>(void* context) where T : Operation => Running.GetValueOrDefault((nint)context) as T;

        /// <summary>不会被移动的一块内存，和持有它的对象一起回收。</summary>
        protected static T[] Pinned<T>(int length = 1) where T : unmanaged => GC.AllocateArray<T>(length, pinned: true);

        protected static char[] Pinned(string text)
        {
            var characters = Pinned<char>(text.Length + 1);
            text.CopyTo(characters);
            return characters;
        }

        protected static T* Address<T>(T[] pinned) where T : unmanaged => (T*)Unsafe.AsPointer(ref pinned[0]);
    }

    private sealed class Browsing(DnsServiceDiscovery owner) : Operation
    {
        private readonly char[] _query = Pinned(Domain);
        private readonly DNS_SERVICE_BROWSE_REQUEST[] _request = Pinned<DNS_SERVICE_BROWSE_REQUEST>();
        private readonly DNS_SERVICE_CANCEL[] _cancel = Pinned<DNS_SERVICE_CANCEL>();
        private bool _hasStarted;

        public void Start()
        {
            _request[0] = new DNS_SERVICE_BROWSE_REQUEST { Version = RequestVersion, QueryName = Address(_query), pQueryContext = Context };
            _request[0].Anonymous.pBrowseCallback = &OnBrowsed;
            Enter();
            var status = PInvoke.DnsServiceBrowse(Address(_request), Address(_cancel));
            _hasStarted = status == PInvoke.DNS_REQUEST_PENDING;
            if (_hasStarted) return;
            Leave();
            Log.Warn($"同步：无法在局域网里寻找设备（{status}）");
        }

        public void Cancel()
        {
            if (_hasStarted) PInvoke.DnsServiceBrowseCancel(Address(_cancel));
        }

        public void DidComplete(uint status, DNS_RECORDW* records)
        {
            if (status == (uint)WIN32_ERROR.ERROR_CANCELLED)
            {
                Leave();
                return;
            }
            for (var record = records; record != null; record = record->pNext)
            {
                if (record->wType != PInvoke.DNS_TYPE_PTR) continue;
                var full = record->Data.PTR.pNameHost.ToString()?.TrimEnd('.');
                if (full is null || !full.EndsWith("." + Domain, StringComparison.OrdinalIgnoreCase)) continue;
                owner.DidHear(this, full[..^(Domain.Length + 1)]);
            }
        }
    }

    private sealed class Resolving(DnsServiceDiscovery owner, Found found) : Operation
    {
        private readonly char[] _query = Pinned($"{found.Name}.{Domain}");
        private readonly DNS_SERVICE_RESOLVE_REQUEST[] _request = Pinned<DNS_SERVICE_RESOLVE_REQUEST>();
        private readonly DNS_SERVICE_CANCEL[] _cancel = Pinned<DNS_SERVICE_CANCEL>();
        private int _isDone;

        public void Start()
        {
            _request[0] = new DNS_SERVICE_RESOLVE_REQUEST
            {
                Version = RequestVersion, QueryName = Address(_query), pResolveCompletionCallback = &OnResolved, pQueryContext = Context,
            };
            Enter();
            var status = PInvoke.DnsServiceResolve(Address(_request), Address(_cancel));
            if (status == PInvoke.DNS_REQUEST_PENDING)
            {
                _ = Task.Delay(ResolveTimeout).ContinueWith(_ => GiveUp(), TaskScheduler.Default);
                return;
            }
            Leave();
            Log.Warn($"同步：无法解析局域网里的设备（{status}）");
            Finish(null);
        }

        private void GiveUp()
        {
            // 已经有结果的不能再取消：系统可能已经收回了它的句柄。
            if (Finish(null)) PInvoke.DnsServiceResolveCancel(Address(_cancel));
        }

        public void DidComplete(uint status, DNS_SERVICE_INSTANCE* instance)
        {
            Leave();
            Finish(status == 0 && instance != null ? Read(found.Name, instance) : null);
        }

        private bool Finish(SyncService? service)
        {
            if (Interlocked.Exchange(ref _isDone, 1) != 0) return false;
            owner.DidResolve(found, service);
            return true;
        }

        private static SyncService Read(string name, DNS_SERVICE_INSTANCE* instance)
        {
            var text = new Dictionary<string, string>(StringComparer.Ordinal);
            for (var index = 0; index < Math.Min(instance->dwPropertyCount, 32); index++)
            {
                if (instance->keys[index].ToString() is { } key) text.TryAdd(key, instance->values[index].ToString() ?? "");
            }
            List<SyncEndpoint> endpoints = [];
            if (instance->ip4Address != null) endpoints.Add(new SyncEndpoint(new IPAddress(*instance->ip4Address).ToString(), instance->wPort));
            // 对方有几块网卡时，系统只给出其中一个地址，不一定是能通的那个。拨主机名时系统会查到全部地址。
            if (instance->pszHostName.ToString()?.TrimEnd('.') is { Length: > 0 } host) endpoints.Add(new SyncEndpoint(host, instance->wPort));
            return new SyncService(name, text, endpoints);
        }
    }

    private sealed class Registration(string name, ushort port, IReadOnlyDictionary<string, string> text) : Operation
    {
        private readonly Lock _state = new();
        private readonly DNS_SERVICE_REGISTER_REQUEST[] _request = Pinned<DNS_SERVICE_REGISTER_REQUEST>();
        private DNS_SERVICE_INSTANCE* _instance;
        private bool _isRegistered;
        private bool _isUnwanted;

        public void Start()
        {
            // 地址留空，由系统按每块网卡自己的地址回答。
            _instance = PInvoke.DnsServiceConstructInstance(
                $"{name}.{Domain}", $"{Dns.GetHostName()}.local", null, null, port, 0, 0, [.. text.Keys], [.. text.Values]);
            _request[0] = new DNS_SERVICE_REGISTER_REQUEST
            {
                Version = RequestVersion, pServiceInstance = _instance, pRegisterCompletionCallback = &OnRegistered, pQueryContext = Context,
            };
            Enter();
            var status = _instance == null ? (uint)WIN32_ERROR.ERROR_OUTOFMEMORY : PInvoke.DnsServiceRegister(Address(_request), null);
            if (status != PInvoke.DNS_REQUEST_PENDING) Fail(status);
        }

        public void Stop()
        {
            lock (_state)
            {
                _isUnwanted = true;
                // 还在登记的话，等它登记完再撤回。
                if (!_isRegistered) return;
            }
            Withdraw();
        }

        public void DidComplete(uint status)
        {
            lock (_state)
            {
                if (_isRegistered)
                {
                    // 撤回完成。没有要求撤回时的通知不用管。
                    if (_isUnwanted) Release();
                    return;
                }
                if (status == 0) _isRegistered = true;
                if (_isRegistered && !_isUnwanted) return;
            }
            if (status == 0) Withdraw(); else Fail(status);
        }

        /// <summary>撤回时必须给出登记时的同一个请求。</summary>
        private void Withdraw()
        {
            if (PInvoke.DnsServiceDeRegister(Address(_request), null) != PInvoke.DNS_REQUEST_PENDING) Release();
        }

        private void Fail(uint status)
        {
            Log.Warn($"同步：无法在局域网里广播（{status}）");
            Release();
        }

        private void Release()
        {
            Leave();
            if (_instance != null) PInvoke.DnsServiceFreeInstance(_instance);
            _instance = null;
        }
    }

    // ───────────── 回调 ─────────────

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static void OnBrowsed(uint status, void* context, DNS_RECORDW* records)
    {
        try
        {
            Operation.Find<Browsing>(context)?.DidComplete(status, records);
        }
        catch (Exception error)
        {
            // 异常不能穿过原生回调边界，否则进程会直接退出。
            Log.Error("同步：处理局域网里找到的设备失败", error);
        }
        if (records != null) PInvoke.DnsFree(records, DNS_FREE_TYPE.DnsFreeRecordList);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static void OnResolved(uint status, void* context, DNS_SERVICE_INSTANCE* instance)
    {
        try
        {
            Operation.Find<Resolving>(context)?.DidComplete(status, instance);
        }
        catch (Exception error)
        {
            Log.Error("同步：解析局域网里的设备失败", error);
        }
        if (instance != null) PInvoke.DnsServiceFreeInstance(instance);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static void OnRegistered(uint status, void* context, DNS_SERVICE_INSTANCE* instance)
    {
        try
        {
            Operation.Find<Registration>(context)?.DidComplete(status);
        }
        catch (Exception error)
        {
            Log.Error("同步：处理广播结果失败", error);
        }
        if (instance != null) PInvoke.DnsServiceFreeInstance(instance);
    }
}
