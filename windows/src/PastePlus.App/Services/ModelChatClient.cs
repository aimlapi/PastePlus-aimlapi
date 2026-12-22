using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using PastePlus.Core.Agents;
using PastePlus.Core.Services;
using Windows.Security.Credentials;

namespace PastePlus.App.Services;

/// <summary>AI 模型服务的 API Key，存在 Windows 凭据库，按服务 ID 区分；不写入设置文件。</summary>
internal static class AgentCredentialStore
{
    private const string Resource = "PastePlus.AgentEndpoints";

    public static string? Load(ModelEndpointConfiguration endpoint)
    {
        try
        {
            var saved = new PasswordVault().Retrieve(Resource, ModelEndpointPolicy.CredentialKey(endpoint));
            saved.RetrievePassword();
            return string.IsNullOrEmpty(saved.Password) ? null : saved.Password;
        }
        catch { return null; } // 没有保存过时 PasswordVault 直接抛 COM 异常
    }

    public static void Save(ModelEndpointConfiguration endpoint, string secret)
    {
        Remove(endpoint);
        new PasswordVault().Add(new PasswordCredential(Resource, ModelEndpointPolicy.CredentialKey(endpoint), secret));
    }

    public static void Remove(ModelEndpointConfiguration endpoint)
    {
        try
        {
            var vault = new PasswordVault();
            vault.Remove(vault.Retrieve(Resource, ModelEndpointPolicy.CredentialKey(endpoint)));
        }
        catch { }
    }
}

internal sealed record DiscoveredModelService(ModelEndpointPreset Preset, IReadOnlyList<string> Models);

/// <summary>调用 OpenAI 兼容 / Anthropic 模型服务（对应 mac ModelChatClient）；连接、代理与禁止重定向沿用翻译服务的客户端。</summary>
internal static class ModelChatClient
{
    private const int MaximumResponseBytes = 16 * 1024 * 1024;

    public static async Task<string> CompleteAsync(ModelEndpointConfiguration endpoint, string systemPrompt, string userPrompt, byte[]? imagePng, TimeSpan timeout, CancellationToken cancel, string? key = null)
    {
        var model = endpoint.ModelIdentifier.Trim();
        if (model.Length == 0) throw new LocalAgentException(L($"「{endpoint.Name}」还没有填写模型名称，请在「设置 › AI 与 Agent」中补上。", $"\"{endpoint.Name}\" has no model name. Set one in Settings › AI & Agents."));
        if (!ModelEndpointPolicy.TryNormalize(endpoint.BaseUrl, endpoint.ProtocolKind, out var uri, out var problem) || uri is null) throw new LocalAgentException(problem ?? L("模型服务地址无效。", "The model service URL is invalid."));
        key ??= AgentCredentialStore.Load(endpoint);
        if (string.IsNullOrEmpty(key) && !ModelEndpointPolicy.IsLoopbackHost(uri.Host)) throw new LocalAgentException(L($"「{endpoint.Name}」需要先填写 API Key。", $"\"{endpoint.Name}\" requires an API key."));

        var image = endpoint.SupportsVision == false ? null : imagePng;
        var (status, body) = await PostAsync(uri, endpoint.ProtocolKind, key, model, systemPrompt, userPrompt, image, timeout, cancel).ConfigureAwait(false);
        // 没标明是否支持图片的服务（多为本机纯文本模型）拒收图片时，改用识别出的文字再试一次。
        if (image is not null && endpoint.SupportsVision is null && status is 400 or 415 or 422)
            (status, body) = await PostAsync(uri, endpoint.ProtocolKind, key, model, systemPrompt, userPrompt, null, timeout, cancel).ConfigureAwait(false);
        if (status is < 200 or >= 300) throw HttpError(status, body);
        return ModelChatProtocol.ParseReply(endpoint.ProtocolKind, body) ?? throw new LocalAgentException(L("无法解析模型返回的结果。", "Could not parse the model response."));
    }

    public static async Task<IReadOnlyList<string>> ModelsAsync(ModelEndpointConfiguration endpoint, CancellationToken cancel, string? key = null)
    {
        if (!ModelEndpointPolicy.TryNormalize(endpoint.BaseUrl, endpoint.ProtocolKind, out var uri, out var problem) || uri is null) throw new LocalAgentException(problem ?? L("模型服务地址无效。", "The model service URL is invalid."));
        if (!ModelEndpointPolicy.TryDeriveModelsEndpoint(uri, out var models) || models is null) throw new LocalAgentException(L("无法从这个地址推导模型列表接口，请手动填写模型名称。", "Cannot derive a model list URL; enter the model name manually."));
        using var request = new HttpRequestMessage(HttpMethod.Get, models);
        Authorize(request, endpoint.ProtocolKind, key ?? AgentCredentialStore.Load(endpoint));
        var (status, body) = await SendAsync(request, TimeSpan.FromSeconds(10), cancel).ConfigureAwait(false);
        if (status is < 200 or >= 300) throw HttpError(status, body);
        return ModelEndpointPolicy.ParseModelIds(body);
    }

    /// <summary>扫描本机正在运行的 Ollama / LM Studio，每个最多等 1 秒。</summary>
    public static async Task<IReadOnlyList<DiscoveredModelService>> ScanLocalAsync(CancellationToken cancel)
    {
        var found = await Task.WhenAll(ModelEndpointPolicy.BuiltInPresets.Where(preset => preset.IsLocalLoopback).Select(async preset =>
        {
            try
            {
                ModelEndpointPolicy.TryNormalize(preset.BaseUrl, preset.ProtocolKind, out var uri, out _);
                ModelEndpointPolicy.TryDeriveModelsEndpoint(uri!, out var models);
                using var request = new HttpRequestMessage(HttpMethod.Get, models);
                var (status, body) = await SendAsync(request, TimeSpan.FromSeconds(1), cancel).ConfigureAwait(false);
                return status is >= 200 and < 300 ? new DiscoveredModelService(preset, ModelEndpointPolicy.ParseModelIds(body)) : null;
            }
            catch (Exception) when (!cancel.IsCancellationRequested) { return null; }
        })).ConfigureAwait(false);
        return [.. found.OfType<DiscoveredModelService>()];
    }

    private static async Task<(int Status, string Body)> PostAsync(Uri uri, ModelProtocolKind protocol, string? key, string model, string systemPrompt, string userPrompt, byte[]? image, TimeSpan timeout, CancellationToken cancel)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, uri)
        {
            Content = new StringContent(await Task.Run(() => ModelChatProtocol.BuildRequest(protocol, model, systemPrompt, userPrompt, image), cancel).ConfigureAwait(false), Encoding.UTF8, "application/json"),
        };
        Authorize(request, protocol, key);
        return await SendAsync(request, timeout, cancel).ConfigureAwait(false);
    }

    private static void Authorize(HttpRequestMessage request, ModelProtocolKind protocol, string? key)
    {
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        if (protocol == ModelProtocolKind.AnthropicMessages) request.Headers.Add("anthropic-version", ModelChatProtocol.AnthropicVersion);
        if (string.IsNullOrEmpty(key)) return;
        // 粘贴来的 Key 可能带不可见字符，直接写进请求头会抛出难懂的格式异常。
        if (key.Any(ch => ch is < '!' or > '~')) throw new LocalAgentException(L("API Key 含有无效字符，请重新粘贴。", "The API key contains invalid characters. Paste it again."));
        if (protocol == ModelProtocolKind.AnthropicMessages) request.Headers.Add("x-api-key", key);
        else request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key);
    }

    private static async Task<(int Status, string Body)> SendAsync(HttpRequestMessage request, TimeSpan timeout, CancellationToken cancel)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        deadline.CancelAfter(timeout);
        try
        {
            using var response = await TranslationService.GetClient(request.RequestUri!).SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token).ConfigureAwait(false);
            await using var stream = await response.Content.ReadAsStreamAsync(deadline.Token).ConfigureAwait(false);
            return ((int)response.StatusCode, await TranslationService.ReadUtf8WithLimitAsync(stream, MaximumResponseBytes, deadline.Token).ConfigureAwait(false));
        }
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested)
        {
            throw new LocalAgentException(L($"模型服务在 {timeout.TotalSeconds:0} 秒内没有响应。", $"The model service did not respond within {timeout.TotalSeconds:0}s."));
        }
        catch (HttpRequestException error)
        {
            throw new LocalAgentException(L($"无法连接模型服务：{error.Message}", $"Cannot reach the model service: {error.Message}"));
        }
    }

    private static LocalAgentException HttpError(int status, string body) => ModelEndpointPolicy.TryExtractErrorMessage(body) is { } detail
        ? new(L($"模型服务返回 HTTP {status}：{detail}", $"The model service returned HTTP {status}: {detail}"))
        : new(L($"模型服务返回错误 HTTP {status}。", $"The model service returned HTTP {status}."));
}
