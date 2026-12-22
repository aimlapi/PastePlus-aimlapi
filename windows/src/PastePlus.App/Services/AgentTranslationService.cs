using PastePlus.Core.Agents;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;

namespace PastePlus.App.Services;

/// <summary>用 AI 引擎（本机 CLI 或模型服务）翻译识别出的文字；没有选引擎时仍走用户自己填写的翻译接口。</summary>
internal static class AgentTranslationService
{
    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(60);

    /// <summary>设置里选定的翻译引擎；为空、已删除或不再支持时返回 null，退回自定义接口。</summary>
    public static LocalAgentTarget? Target(AppSettings settings)
    {
        var id = settings.ScreenshotTranslationProviderID;
        if (id.Length == 0) return null;
        if (LocalAgentProviderId.ParseCli(id) is { } agentId)
            return LocalAgentCli.SupportedIds.Contains(agentId) && AgentRegistry.Descriptor(agentId, settings.CustomAgentDescriptors) is { } agent ? new(agent, null) : null;
        return settings.AgentEndpoints.FirstOrDefault(endpoint => endpoint.Id == id) is { } match ? new(null, match) : null;
    }

    public static async Task<(string Text, LocalAgentTiming Timing)> TranslateAsync(LocalAgentTarget target, string text, string? targetLanguage, AppSettings settings, CancellationToken cancel)
    {
        if (string.IsNullOrWhiteSpace(text)) throw new LocalAgentException(L("没有可翻译的文字。", "There is no text to translate."));
        var language = string.IsNullOrWhiteSpace(targetLanguage) ? L("简体中文", "繁體中文", "English") : targetLanguage.Trim();
        // WinUI 文本框用 \r 换行，统一成 \n，译文才能保持原来的分行。
        var (system, user) = LocalAgentTranslation.BuildPrompts([text.ReplaceLineEndings("\n")], language);
        var result = await LocalAgentRuntime.RunAsync(target, new LocalAgentTurnRequest(system, user, null, Timeout).With(target.DefaultPreference(settings)), null, cancel);
        var translated = LocalAgentTranslation.Parse(result.Text, 1) ?? throw new LocalAgentException(L("AI 没有返回有效的译文，请重试。", "The AI returned no usable translation. Please try again."));
        return (translated[0], result.Timing);
    }
}
