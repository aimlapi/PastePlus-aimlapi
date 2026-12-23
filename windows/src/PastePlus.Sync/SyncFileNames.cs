using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PastePlus.Sync;

/// <summary>设备的系统。以后会有新的平台，这个版本不认识也不能拒收整条消息，转告别人时还要原样保留。</summary>
[JsonConverter(typeof(Converter))]
public readonly record struct SyncPlatform(string Value)
{
    public static readonly SyncPlatform Mac = new("mac");
    public static readonly SyncPlatform Windows = new("win");

    public override string ToString() => Value;

    internal sealed class Converter : JsonConverter<SyncPlatform>
    {
        public override SyncPlatform Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options) =>
            new(reader.GetString() ?? throw new JsonException());

        public override void Write(Utf8JsonWriter writer, SyncPlatform value, JsonSerializerOptions options) => writer.WriteStringValue(value.Value);
    }
}

/// <summary>
/// 把对方发来的相对路径变成能在本机安全创建的相对路径。
///
/// 对方也是自己的设备，但文件名仍然当作不可信输入处理：拒绝越界路径，替换系统不允许的字符，
/// 处理保留名、过长的名字，以及大小写不同但在本机会互相覆盖的重名。
/// </summary>
internal sealed class SyncFileNameResolver(SyncPlatform platform)
{
    private const int MaximumNameBytes = 240;
    private static readonly HashSet<string> Reserved = new(StringComparer.Ordinal) { "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$" };

    /// <summary>原路径 → 本机路径。同一个文件夹下的内容要落到同一个本机文件夹里。</summary>
    private readonly Dictionary<string, string> _resolved = new(StringComparer.Ordinal);
    /// <summary>每个本机文件夹里已经占用的名字。</summary>
    private readonly Dictionary<string, HashSet<string>> _taken = new(StringComparer.Ordinal);

    /// <summary>返回 null 表示路径越界或无法使用，应整份拒收。结果仍用 <c>/</c> 分隔。</summary>
    public string? Resolve(string path)
    {
        var components = path.Split('/');
        if (components.Length > 64) return null;
        var (original, local) = ("", "");
        foreach (var component in components)
        {
            if (component is "" or "." or "..") return null;
            original = original.Length == 0 ? component : $"{original}/{component}";
            if (_resolved.TryGetValue(original, out var known))
            {
                local = known;
                continue;
            }
            var name = Unique(SafeName(component, platform), local);
            local = local.Length == 0 ? name : $"{local}/{name}";
            _resolved[original] = local;
        }
        return local;
    }

    private string Unique(string name, string parent)
    {
        if (!_taken.TryGetValue(parent, out var taken)) _taken[parent] = taken = new HashSet<string>(StringComparer.Ordinal);
        var candidate = name;
        for (var number = 2; !taken.Add(SyncBytes.Nfc(candidate).ToLowerInvariant()); number++)
        {
            var (stem, suffix) = SplitExtension(name);
            candidate = $"{stem} ({number}){suffix}";
        }
        return candidate;
    }

    internal static string SafeName(string name, SyncPlatform platform)
    {
        var isWindows = platform == SyncPlatform.Windows;
        var safe = SyncBytes.Nfc(name).ToCharArray();
        for (var index = 0; index < safe.Length; index++)
        {
            if (safe[index] is < '\u0020' or '\u007F' or '/' || (isWindows && "<>:\"\\|?*".Contains(safe[index]))) safe[index] = '_';
        }
        var text = new string(safe);
        if (isWindows)
        {
            text = text.TrimEnd('.', ' ');
            var stem = text.Split('.', 2)[0].Trim(' ').ToUpperInvariant();
            var isNumbered = stem.Length == 4 && (stem.StartsWith("COM", StringComparison.Ordinal) || stem.StartsWith("LPT", StringComparison.Ordinal))
                && "123456789¹²³".Contains(stem[3]);
            if (Reserved.Contains(stem) || isNumbered) text = "_" + text;
        }
        return Shorten(text is "" or "." or ".." ? "_" : text);
    }

    /// <summary>名字最长 240 字节（留出「 (2)」的位置），保留扩展名。</summary>
    private static string Shorten(string name)
    {
        if (Encoding.UTF8.GetByteCount(name) <= MaximumNameBytes) return name;
        var (stem, suffix) = SplitExtension(name);
        if (Encoding.UTF8.GetByteCount(suffix) > 32) (stem, suffix) = (name, "");
        var room = MaximumNameBytes - Encoding.UTF8.GetByteCount(suffix);
        var (length, bytes) = (0, 0);
        foreach (var rune in stem.EnumerateRunes())
        {
            if (bytes + rune.Utf8SequenceLength > room) break;
            bytes += rune.Utf8SequenceLength;
            length += rune.Utf16SequenceLength;
        }
        return stem[..length] + suffix;
    }

    /// <summary>「.gitignore」这样以点开头的名字没有扩展名。</summary>
    internal static (string Stem, string Suffix) SplitExtension(string name)
    {
        var dot = name.LastIndexOf('.');
        return dot <= 0 ? (name, "") : (name[..dot], name[dot..]);
    }

    /// <summary>
    /// 符号链接只接受始终留在同一个顶层文件夹里的相对路径。
    ///
    /// 几条链接可以串起来绕到外面（<c>a → ..</c>，<c>b → a/..</c>），所以要像系统那样逐级展开，不能只看字面。
    /// </summary>
    /// <param name="links">整份清单里的链接，路径 → 目标。</param>
    public static bool LinksStayInside(IReadOnlyDictionary<string, string> links) => links.All(link =>
    {
        var place = link.Key.Split('/', StringSplitOptions.RemoveEmptyEntries).ToList();
        if (place.Count < 2 || !IsPlainLink(link.Value)) return false;
        var top = place[0];
        place.RemoveAt(place.Count - 1);
        var pending = new Stack<string>(link.Value.Split('/', StringSplitOptions.RemoveEmptyEntries).Reverse());
        var hops = 0;
        while (pending.TryPop(out var component))
        {
            if (component == ".") continue;
            if (component == "..") place.RemoveAt(place.Count - 1); else place.Add(component);
            if (place.Count == 0 || place[0] != top) return false;
            if (!links.TryGetValue(string.Join('/', place), out var next)) continue;
            if (++hops > 32 || !IsPlainLink(next)) return false;
            place.RemoveAt(place.Count - 1);
            foreach (var part in next.Split('/', StringSplitOptions.RemoveEmptyEntries).Reverse()) pending.Push(part);
        }
        return true;
    });

    private static bool IsPlainLink(string target) =>
        target.Length > 0 && target[0] != '/' && !target.Contains('\0') && Encoding.UTF8.GetByteCount(target) <= 1024;
}
