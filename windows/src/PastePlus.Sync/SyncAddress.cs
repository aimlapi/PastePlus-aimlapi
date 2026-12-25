using System.Globalization;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text.Json.Serialization;

namespace PastePlus.Sync;

/// <summary>判断一个地址属于哪种网络。只接受来自私有网段和组网工具网段的连接。</summary>
internal enum SyncNetworkKind
{
    Loopback,
    Lan,
    /// <summary>Tailscale 及同类工具使用的网段。</summary>
    Overlay,
    LinkLocal,
    /// <summary>代理软件的虚拟地址，拨过去不通。</summary>
    Excluded,
    Public,
}

/// <summary>一个可以拨号的地址。</summary>
[method: JsonConstructor]
public readonly record struct SyncEndpoint(string Host, ushort Port)
{
    public SyncEndpoint(string host) : this(host, SyncProtocol.DefaultPort)
    {
    }

    /// <summary>接受 <c>100.64.0.3</c>、<c>my-mac.tail1234.ts.net</c>、<c>192.168.1.5:47823</c>、<c>[fd7a::1]:47823</c>。</summary>
    public static SyncEndpoint? Parse(string input)
    {
        var text = input.Trim();
        if (text.Length is 0 or > 253 + 8) return null;
        var port = SyncProtocol.DefaultPort;
        if (text[0] == '[')
        {
            var close = text.IndexOf(']');
            if (close < 0) return null;
            var tail = text[(close + 1)..];
            if (tail.Length > 0 && (tail[0] != ':' || !TryPort(tail[1..], out port))) return null;
            text = text[1..close];
            if (SyncAddress.Bytes(text)?.Length != 16) return null;
        }
        else if (text.Count(character => character == ':') == 1)
        {
            var parts = text.Split(':');
            if (!TryPort(parts[1], out port)) return null;
            text = parts[0];
        }
        if (SyncAddress.Bytes(text) is not null) return new SyncEndpoint(text, port);
        // 不是 IP 就当作域名，只允许域名里会出现的字符。
        var labels = text.Split('.');
        var isAllDigits = labels.All(label => label.Length > 0 && label.All(char.IsAsciiDigit));
        return !isAllDigits && labels.All(IsLabel) ? new SyncEndpoint(text, port) : null;
    }

    private static bool TryPort(string text, out ushort port) =>
        ushort.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out port) && port > 0;

    private static bool IsLabel(string label) =>
        label.Length is > 0 and <= 63 && label[0] != '-' && label[^1] != '-' && label.All(character => char.IsAsciiLetterOrDigit(character) || character == '-');

    public override string ToString() => Host.Contains(':') ? $"[{Host}]:{Port}" : $"{Host}:{Port}";
}

internal static class SyncAddress
{
    /// <summary>IPv4 返回 4 字节，IPv6 返回 16 字节；映射成 IPv6 的 IPv4 地址按 IPv4 处理。</summary>
    public static byte[]? Bytes(string host)
    {
        var percent = host.IndexOf('%');
        var text = percent < 0 ? host : host[..percent];
        if (!text.Contains(':')) return V4(text);
        // 系统的解析很宽松，连方括号和端口都收，所以先限制字符。
        if (text.Any(character => !char.IsAsciiHexDigit(character) && character is not (':' or '.')) || !IPAddress.TryParse(text, out var address)) return null;
        return Unmap(address).GetAddressBytes();
    }

    /// <summary>系统的解析会把 <c>1</c>、<c>127.1</c>、<c>0x7f.0.0.1</c> 也当成 IP，这里只认四段十进制。</summary>
    private static byte[]? V4(string text)
    {
        var parts = text.Split('.');
        if (parts.Length != 4) return null;
        var bytes = new byte[4];
        for (var index = 0; index < 4; index++)
        {
            if (parts[index].Length > 1 && parts[index][0] == '0') return null;
            if (!byte.TryParse(parts[index], NumberStyles.None, CultureInfo.InvariantCulture, out bytes[index])) return null;
        }
        return bytes;
    }

    public static IPAddress Unmap(IPAddress address) => address.IsIPv4MappedToIPv6 ? address.MapToIPv4() : address;

    /// <summary>不带网卡后缀的写法。</summary>
    public static string Host(IPAddress address)
    {
        var text = Unmap(address).ToString();
        var percent = text.IndexOf('%');
        return percent < 0 ? text : text[..percent];
    }

    public static SyncNetworkKind Kind(string host)
    {
        if (Bytes(host) is not { } bytes) return SyncNetworkKind.Public;
        if (bytes.Length == 4)
        {
            return (bytes[0], bytes[1]) switch
            {
                (127, _) => SyncNetworkKind.Loopback,
                (10, _) or (192, 168) or (172, >= 16 and <= 31) => SyncNetworkKind.Lan,
                (100, >= 64 and <= 127) => SyncNetworkKind.Overlay,
                (169, 254) => SyncNetworkKind.LinkLocal,
                (198, 18 or 19) => SyncNetworkKind.Excluded,
                _ => SyncNetworkKind.Public,
            };
        }
        if (IPAddress.IsLoopback(new IPAddress(bytes))) return SyncNetworkKind.Loopback;
        if (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80) return SyncNetworkKind.LinkLocal;
        if (bytes.AsSpan().StartsWith<byte>([0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0])) return SyncNetworkKind.Overlay;
        return (bytes[0] & 0xFE) == 0xFC ? SyncNetworkKind.Lan : SyncNetworkKind.Public;
    }

    /// <summary>本机一块网卡上的一个地址。</summary>
    internal sealed record Interface(string Host, int PrefixLength)
    {
        /// <summary>对方和这块网卡在同一个网段里。</summary>
        public bool Contains(byte[] other)
        {
            if (Bytes(Host) is not { } mine || mine.Length != other.Length || PrefixLength <= 0 || PrefixLength > mine.Length * 8) return false;
            for (var bit = 0; bit < PrefixLength; bit++)
            {
                if (((mine[bit / 8] ^ other[bit / 8]) >> (7 - bit % 8) & 1) == 1) return false;
            }
            return true;
        }
    }

    /// <summary>和这个地址的连接走的是哪种网络。拿不准就说拿不准，不能让用户去猜。</summary>
    public static SyncConnection Route(string host, Func<IEnumerable<Interface>>? interfaces = null)
    {
        var cards = interfaces ?? LocalInterfaces;
        return Kind(host) switch
        {
            SyncNetworkKind.LinkLocal => SyncConnection.Lan,
            // 100.64.0.0/10 也可能是别的组网工具在用。本机有 Tailscale 专用的 IPv6 地址，才能确定是它。
            SyncNetworkKind.Overlay => cards().Any(card => Kind(card.Host) == SyncNetworkKind.Overlay && Bytes(card.Host)?.Length == 16)
                ? SyncConnection.Tailscale : SyncConnection.Other,
            SyncNetworkKind.Lan or SyncNetworkKind.Public =>
                Bytes(host) is { } bytes && cards().Any(card => card.Contains(bytes)) ? SyncConnection.Lan : SyncConnection.Other,
            _ => SyncConnection.Other,
        };
    }

    /// <summary>
    /// 只有这些来源的连接才会被理会：私有网段、组网工具，以及和本机在同一网段的地址。
    ///
    /// 最后一条是为了公网 IPv6：家里的电脑大多有公网 IPv6 地址，自动发现常会选中它，两台电脑其实仍在同一个局域网。
    /// </summary>
    public static bool AcceptsInbound(string host, bool allowsLoopback = false, Func<IEnumerable<Interface>>? interfaces = null) => Kind(host) switch
    {
        SyncNetworkKind.Lan or SyncNetworkKind.Overlay or SyncNetworkKind.LinkLocal => true,
        SyncNetworkKind.Loopback => allowsLoopback,
        SyncNetworkKind.Excluded => false,
        _ => Bytes(host) is { } bytes && (interfaces ?? LocalInterfaces)().Any(card => card.Contains(bytes)),
    };

    /// <summary>
    /// 本机可以告诉对方的地址。链路本地地址离开这台电脑就没有意义，公网地址对方拨进来也会被拒绝，都不包含。
    /// </summary>
    public static IReadOnlyList<string> LocalAddresses() =>
        Sorted(LocalInterfaces().Select(card => card.Host).Where(host => Kind(host) is SyncNetworkKind.Lan or SyncNetworkKind.Overlay));

    public static IReadOnlyList<Interface> LocalInterfaces()
    {
        List<(Interface Card, bool HasGateway)> found = [];
        try
        {
            foreach (var adapter in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (adapter.OperationalStatus != OperationalStatus.Up || adapter.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                var properties = adapter.GetIPProperties();
                var hasGateway = properties.GatewayAddresses.Any(gateway => !gateway.Address.Equals(IPAddress.Any) && !gateway.Address.Equals(IPAddress.IPv6Any));
                foreach (var unicast in properties.UnicastAddresses)
                {
                    var host = Host(unicast.Address);
                    if (unicast.Address.AddressFamily is not (AddressFamily.InterNetwork or AddressFamily.InterNetworkV6)
                        || found.Any(item => item.Card.Host == host)) continue;
                    found.Add((new Interface(host, unicast.PrefixLength), hasGateway));
                }
            }
        }
        catch (NetworkInformationException)
        {
            // 网卡正在变化，下次变化通知时会再读一遍。
        }
        // WSL、Hyper-V、虚拟机软件的虚拟网卡没有网关，别的电脑也连不到，排在真实网卡后面。
        return [.. found.OrderByDescending(item => item.HasGateway).Select(item => item.Card)];
    }

    /// <summary>局域网在前，组网工具在后；IPv4 在前。</summary>
    public static IReadOnlyList<string> Sorted(IEnumerable<string> hosts) =>
        [.. hosts.OrderBy(host => (Kind(host) == SyncNetworkKind.Overlay ? 2 : 0) + (Bytes(host)?.Length == 4 ? 0 : 1))];
}
