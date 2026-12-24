using PastePlus.Core.Services;
using Xunit;

namespace PastePlus.Tests;

public sealed class Wave2AgentCoreTests
{
    [Fact]
    public void BuiltInAgentDescriptorsContainExpectedDesktopAndCliAgents()
    {
        var all = AgentRegistry.BuiltInDescriptors;
        Assert.Equal(14, all.Count);
        Assert.Equal(all.Count, all.Select(a => a.Id).Distinct(StringComparer.Ordinal).Count());

        var claudeDesktop = AgentRegistry.Descriptor("claude-desktop");
        Assert.NotNull(claudeDesktop);
        Assert.Equal("Claude", claudeDesktop!.DisplayName);
        Assert.Contains("com.anthropic.claudefordesktop", claudeDesktop.MacosBundleIdentifiers);
        Assert.Contains("Claude.app", claudeDesktop.MacosAppNames);
        Assert.Contains("Claude.exe", claudeDesktop.WindowsExecutableHints);
        Assert.True(claudeDesktop.Capabilities.HasFlag(AgentCapabilities.AcceptsImagePaste));
        Assert.True(claudeDesktop.Capabilities.HasFlag(AgentCapabilities.AcceptsTextPaste));
        Assert.True(claudeDesktop.IsBuiltIn);
        Assert.True(claudeDesktop.IsEnabled);

        var doubao = AgentRegistry.Descriptor("doubao-desktop");
        Assert.NotNull(doubao);
        Assert.Contains("com.bytedance.doubao.desktop", doubao!.MacosBundleIdentifiers);
        Assert.Contains("com.larus.nova.desktop", doubao.MacosBundleIdentifiers);
        Assert.Contains("Doubao.app", doubao.MacosAppNames);
        Assert.Contains("豆包.app", doubao.MacosAppNames);

        var claudeCli = AgentRegistry.Descriptor("claude-code-cli");
        Assert.NotNull(claudeCli);
        Assert.Equal(["claude"], claudeCli!.CliCommandNames);
        Assert.Equal(AgentPathReferenceStyle.AtPrefix, claudeCli.PathReferenceStyle);
        Assert.True(claudeCli.Capabilities.HasFlag(AgentCapabilities.AcceptsCliPathReference));
        Assert.True(claudeCli.Capabilities.HasFlag(AgentCapabilities.SupportsHeadlessExecution));
        Assert.True(claudeCli.Capabilities.HasFlag(AgentCapabilities.SupportsMcpClient));

        var antigravityCli = AgentRegistry.Descriptor("antigravity-cli");
        Assert.NotNull(antigravityCli);
        Assert.Equal(["agy"], antigravityCli!.CliCommandNames);
    }

    [Fact]
    public void MergedDescriptorsDeduplicatesOverridesAndSkipsDisabledCustomAgents()
    {
        static AgentDescriptor MakeCustom(
            string id,
            string name,
            bool enabled = true,
            AgentPathReferenceStyle style = AgentPathReferenceStyle.PlainQuotedPath) =>
            new(
                Id: id,
                DisplayName: name,
                MacosBundleIdentifiers: [],
                MacosAppNames: [],
                WindowsExecutableHints: [$"{id}.exe"],
                CliCommandNames: [id],
                Capabilities: AgentCapabilities.AcceptsCliPathReference,
                PathReferenceStyle: style,
                IsBuiltIn: false,
                IsEnabled: enabled);

        var custom = new[]
        {
            MakeCustom("cursor-desktop", "Cursor Nightly"),
            MakeCustom("my-agent", "My Agent", enabled: true, style: AgentPathReferenceStyle.MarkdownImage),
            MakeCustom("my-agent", "My Agent v2", enabled: true, style: AgentPathReferenceStyle.AtPrefix),
            MakeCustom("disabled-agent", "Disabled Agent", enabled: false),
        };

        var merged = AgentRegistry.MergedDescriptors(custom);
        Assert.Equal(15, merged.Count);
        Assert.Equal(merged.Count, merged.Select(d => d.Id).Distinct(StringComparer.Ordinal).Count());

        var cursor = AgentRegistry.Descriptor("cursor-desktop", custom);
        Assert.NotNull(cursor);
        Assert.Equal("Cursor Nightly", cursor!.DisplayName);
        Assert.False(cursor.IsBuiltIn);

        var myAgent = AgentRegistry.Descriptor("my-agent", custom);
        Assert.NotNull(myAgent);
        Assert.Equal("My Agent v2", myAgent!.DisplayName);
        Assert.Equal(AgentPathReferenceStyle.AtPrefix, myAgent.PathReferenceStyle);

        Assert.Null(AgentRegistry.Descriptor("disabled-agent", custom));
    }

    [Theory]
    [InlineData(AgentPathReferenceStyle.AtPrefix, "/tmp/shot.png", "@/tmp/shot.png ")]
    [InlineData(AgentPathReferenceStyle.AtPrefix, "/tmp/my screen shot.png", "@\"/tmp/my screen shot.png\" ")]
    [InlineData(AgentPathReferenceStyle.PlainQuotedPath, "/tmp/shot.png", "/tmp/shot.png")]
    [InlineData(AgentPathReferenceStyle.PlainQuotedPath, "C:\\Users\\My User\\shot.png", "\"C:\\Users\\My User\\shot.png\"")]
    [InlineData(AgentPathReferenceStyle.MarkdownImage, "/tmp/shot.png", "![image](/tmp/shot.png)")]
    public void FormatsPathReferenceStylesCorrectly(AgentPathReferenceStyle style, string path, string expected)
    {
        Assert.Equal(expected, style.Format(path));
    }

    [Fact]
    public void BuiltInPresetsContainExpectedProviders()
    {
        var presets = ModelEndpointPolicy.BuiltInPresets;
        Assert.Equal(9, presets.Count);
        Assert.Equal(2, presets.Count(p => p.IsLocalLoopback));

        var anthropic = presets.Single(p => p.Id == "anthropic");
        Assert.Equal(ModelProtocolKind.AnthropicMessages, anthropic.ProtocolKind);
        Assert.Equal("https://api.anthropic.com/v1", anthropic.BaseUrl);
        Assert.Equal("claude-sonnet-5-5", anthropic.DefaultModel);

        var openAi = presets.Single(p => p.Id == "openai");
        Assert.Equal("gpt-6-luna", openAi.DefaultModel);

        var openRouter = presets.Single(p => p.Id == "openrouter");
        Assert.Equal("openai/gpt-6-luna", openRouter.DefaultModel);

        var aimlApi = presets.Single(p => p.Id == "aimlapi");
        Assert.Equal("AI/ML API", aimlApi.Name);
        Assert.Equal("https://api.aimlapi.com/v1", aimlApi.BaseUrl);
        Assert.Equal(ModelProtocolKind.OpenAICompatible, aimlApi.ProtocolKind);
        Assert.Equal("openai/gpt-6-luna", aimlApi.DefaultModel);
        Assert.False(aimlApi.IsLocalLoopback);
        Assert.True(ModelEndpointPolicy.TryNormalize(aimlApi.BaseUrl, out var aimlApiUri, out _));
        Assert.Equal("https://api.aimlapi.com/v1/chat/completions", aimlApiUri!.AbsoluteUri);
        Assert.True(ModelEndpointPolicy.TryDeriveModelsEndpoint(aimlApiUri, out var aimlApiModels));
        Assert.Equal("https://api.aimlapi.com/v1/models", aimlApiModels!.AbsoluteUri);

        Assert.False(ModelEndpointPolicy.SupportsCustomTemperature("gpt-6-luna"));
        Assert.False(ModelEndpointPolicy.SupportsCustomTemperature("openai/gpt-6-luna"));
        Assert.False(ModelEndpointPolicy.SupportsCustomTemperature("o3-mini"));
        Assert.False(ModelEndpointPolicy.SupportsCustomTemperature("gpt-5.2"));
        Assert.True(ModelEndpointPolicy.SupportsCustomTemperature("deepseek-chat"));
        Assert.True(ModelEndpointPolicy.SupportsCustomTemperature("claude-sonnet-5-5"));

        Assert.True(ModelEndpointPolicy.UsesMaxCompletionTokens("gpt-6-luna"));
        Assert.True(ModelEndpointPolicy.UsesMaxCompletionTokens("openai/gpt-6-luna"));
        Assert.True(ModelEndpointPolicy.UsesMaxCompletionTokens("o4-mini"));
        Assert.False(ModelEndpointPolicy.UsesMaxCompletionTokens("deepseek-chat"));
        Assert.False(ModelEndpointPolicy.UsesMaxCompletionTokens("glm-4v-flash"));
    }

    [Theory]
    [InlineData("https://api.openai.com", ModelProtocolKind.OpenAICompatible, "https://api.openai.com/v1/chat/completions")]
    [InlineData("https://api.openai.com/v1", ModelProtocolKind.OpenAICompatible, "https://api.openai.com/v1/chat/completions")]
    [InlineData("https://api.openai.com/v1/chat/completions/", ModelProtocolKind.OpenAICompatible, "https://api.openai.com/v1/chat/completions")]
    [InlineData("https://open.bigmodel.cn/api/paas/v4", ModelProtocolKind.OpenAICompatible, "https://open.bigmodel.cn/api/paas/v4/chat/completions")]
    [InlineData("http://127.0.0.1:11434/v1", ModelProtocolKind.OpenAICompatible, "http://127.0.0.1:11434/v1/chat/completions")]
    [InlineData("http://localhost:1234", ModelProtocolKind.OpenAICompatible, "http://localhost:1234/v1/chat/completions")]
    [InlineData("https://api.anthropic.com", ModelProtocolKind.AnthropicMessages, "https://api.anthropic.com/v1/messages")]
    [InlineData("https://api.anthropic.com/v1", ModelProtocolKind.AnthropicMessages, "https://api.anthropic.com/v1/messages")]
    [InlineData("https://api.anthropic.com/v1/messages/", ModelProtocolKind.AnthropicMessages, "https://api.anthropic.com/v1/messages")]
    [InlineData("https://proxy.example.com/custom-endpoint", ModelProtocolKind.OpenAICompatible, "https://proxy.example.com/custom-endpoint")]
    public void NormalizesValidModelEndpoints(string input, ModelProtocolKind protocolKind, string expected)
    {
        var ok = ModelEndpointPolicy.TryNormalize(input, protocolKind, out var uri, out var error);

        Assert.True(ok, error);
        Assert.NotNull(uri);
        Assert.Null(error);
        Assert.Equal(expected, uri!.AbsoluteUri);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("not-a-url")]
    [InlineData("http://api.openai.com/v1")]
    [InlineData("http://192.168.1.20:11434/v1")]
    [InlineData("ftp://api.openai.com/v1")]
    [InlineData("https://user:pass@api.openai.com/v1")]
    public void RejectsInvalidOrInsecureModelEndpoints(string? input)
    {
        var ok = ModelEndpointPolicy.TryNormalize(input, ModelProtocolKind.OpenAICompatible, out var uri, out var error);

        Assert.False(ok);
        Assert.Null(uri);
        Assert.False(string.IsNullOrWhiteSpace(error));
    }

    [Fact]
    public void UsesAuthorityAsCredentialKey()
    {
        Assert.True(ModelEndpointPolicy.TryNormalize("https://api.openai.com/v1", out var openai, out _));
        Assert.True(ModelEndpointPolicy.TryNormalize("http://127.0.0.1:11434/v1", out var local, out _));

        Assert.Equal("api.openai.com", ModelEndpointPolicy.CredentialKey(openai!));
        Assert.Equal("127.0.0.1:11434", ModelEndpointPolicy.CredentialKey(local!));
    }

    [Theory]
    [InlineData("https://api.openai.com/v1/chat/completions", "https://api.openai.com/v1/models")]
    [InlineData("https://api.anthropic.com/v1/messages", "https://api.anthropic.com/v1/models")]
    [InlineData("https://open.bigmodel.cn/api/paas/v4/chat/completions", "https://open.bigmodel.cn/api/paas/v4/models")]
    [InlineData("http://127.0.0.1:11434/v1/chat/completions", "http://127.0.0.1:11434/v1/models")]
    [InlineData("https://example.com/custom", "https://example.com/custom/models")]
    [InlineData("https://api.openai.com", "https://api.openai.com/v1/models")]
    public void DerivesModelsEndpointFromChatEndpoint(string chatUrl, string expectedModelsUrl)
    {
        Assert.True(ModelEndpointPolicy.TryDeriveModelsEndpoint(new Uri(chatUrl), out var modelsUri));
        Assert.NotNull(modelsUri);
        Assert.Equal(expectedModelsUrl, modelsUri!.AbsoluteUri);
    }

    [Fact]
    public void ParsesModelIdsAndExtractsErrorMessages()
    {
        var openAiBody = """{"object":"list","data":[{"id":"gpt-4.1-mini"},{"id":"deepseek-chat"},{"id":"GPT-4.1-MINI"},{"id":"  "},{"id":"claude-sonnet-4"}]}""";
        Assert.Equal(["claude-sonnet-4", "deepseek-chat", "gpt-4.1-mini"], ModelEndpointPolicy.ParseModelIds(openAiBody));

        var ollamaBody = """{"models":[{"name":"qwen2.5:7b"},{"name":"llama3.2:3b"}]}""";
        Assert.Equal(["llama3.2:3b", "qwen2.5:7b"], ModelEndpointPolicy.ParseModelIds(ollamaBody));

        Assert.Empty(ModelEndpointPolicy.ParseModelIds("not json"));
        Assert.Equal("Incorrect API key provided", ModelEndpointPolicy.TryExtractErrorMessage("""{"error":{"message":"Incorrect API key provided"}}"""));
        Assert.Equal("Rate limit exceeded", ModelEndpointPolicy.TryExtractErrorMessage("""{"message":"Rate limit\nexceeded"}"""));
        Assert.Equal("Invalid model", ModelEndpointPolicy.TryExtractErrorMessage("""{"detail":"Invalid model"}"""));
        Assert.Null(ModelEndpointPolicy.TryExtractErrorMessage("not json"));
    }

    [Fact]
    public void Wave2SettingsAndQuickActionRoundTripThroughSettingsCodec()
    {
        var customAgent = new AgentDescriptor(
            Id: "custom-agent",
            DisplayName: "Custom Agent",
            MacosBundleIdentifiers: ["com.example.ai"],
            MacosAppNames: ["CustomAI.app"],
            WindowsExecutableHints: ["CustomAI.exe"],
            CliCommandNames: ["customai"],
            Capabilities: AgentCapabilities.AcceptsTextPaste | AgentCapabilities.AcceptsCliPathReference,
            PathReferenceStyle: AgentPathReferenceStyle.AtPrefix,
            IsBuiltIn: false,
            IsEnabled: true);

        var endpoint = new ModelEndpointConfiguration(
            Id: "ollama-local",
            Name: "Ollama",
            BaseUrl: "http://127.0.0.1:11434/v1",
            ModelIdentifier: "qwen2.5:7b",
            ProtocolKind: ModelProtocolKind.OpenAICompatible,
            SupportsTools: true,
            SupportsVision: true);

        var settings = new PastePlus.Core.Settings.AppSettings
        {
            PreferredOutboundAgentID = "codex-cli",
            AgentImageMaxPixelEdge = 2400,
            EnableAgentCli = true,
            CustomAgentDescriptors = [customAgent],
            AgentEndpoints = [endpoint],
            ActiveAgentProviderID = "ollama-local",
            SendImageToAgent = false,
            HasAcceptedRemoteAgentPrivacyNotice = true,
            QuickActions =
            [
                new PastePlus.Core.Settings.QuickActionBinding
                {
                    Action = PastePlus.Core.Settings.QuickAction.SendToPreferredAgent,
                    Source = PastePlus.Core.Settings.QuickActionSource.Image,
                    Position = 2,
                },
            ],
        };

        var encoded = PastePlus.Core.Settings.SettingsCodec.Encode(settings);
        var decoded = PastePlus.Core.Settings.SettingsCodec.Decode(PastePlus.Core.Settings.SettingsCodec.Parse(encoded));

        Assert.Equal("codex-cli", decoded.PreferredOutboundAgentID);
        Assert.Equal(2400, decoded.AgentImageMaxPixelEdge);
        Assert.True(decoded.EnableAgentCli);
        Assert.Single(decoded.CustomAgentDescriptors);
        Assert.Equal("custom-agent", decoded.CustomAgentDescriptors[0].Id);
        Assert.Single(decoded.AgentEndpoints);
        Assert.Equal("qwen2.5:7b", decoded.AgentEndpoints[0].ModelIdentifier);
        Assert.Equal("ollama-local", decoded.ActiveAgentProviderID);
        Assert.False(decoded.SendImageToAgent);
        Assert.True(decoded.HasAcceptedRemoteAgentPrivacyNotice);
        Assert.Single(decoded.QuickActions);
        Assert.Equal(PastePlus.Core.Settings.QuickAction.SendToPreferredAgent, decoded.QuickActions[0].Action);
    }

    [Fact]
    public void ModelEndpointPolicyHandlesIpv6LoopbackEmptyUserInfoErrorFallbacksAndCredentialKeys()
    {
        Assert.True(ModelEndpointPolicy.IsLoopbackHost("::1"));
        Assert.True(ModelEndpointPolicy.IsLoopbackHost("[::1]"));
        Assert.False(ModelEndpointPolicy.IsLoopbackHost("127.0.0.2"));

        Assert.True(ModelEndpointPolicy.TryNormalize("http://[::1]:11434/v1", out var ipv6Uri, out var ipv6Error), ipv6Error);
        Assert.NotNull(ipv6Uri);
        Assert.False(ModelEndpointPolicy.TryNormalize("http://127.0.0.2:11434/v1", out _, out _));
        Assert.False(ModelEndpointPolicy.TryNormalize("https://@api.openai.com/v1", out _, out _));

        Assert.Empty(ModelEndpointPolicy.ParseModelIds("[1, 2, 3]"));
        Assert.Empty(ModelEndpointPolicy.ParseModelIds("\"scalar\""));

        Assert.Equal("y", ModelEndpointPolicy.TryExtractErrorMessage("""{"error":"x","message":"y"}"""));
        Assert.Equal("Bad", ModelEndpointPolicy.TryExtractErrorMessage("""{"error":{"message":400},"detail":"Bad"}"""));

        Assert.Equal(string.Empty, ModelEndpointPolicy.CredentialKey(new Uri("/relative/path", UriKind.Relative)));
        Assert.Equal(
            "endpoint.ep-42",
            ModelEndpointPolicy.CredentialKey(new ModelEndpointConfiguration(" ep-42 ", "Custom", "https://api.openai.com/v1", "gpt-4.1-mini")));
        Assert.Equal(
            "api.openai.com",
            ModelEndpointPolicy.CredentialKey(new ModelEndpointConfiguration("   ", "Fallback", "https://api.openai.com/v1", "gpt-4.1-mini")));
    }

    [Fact]
    public void SettingsCodecHandlesLegacyCorruptSubtreesLossyArraysFlexibleNumbersClampingAndUnknownKeys()
    {
        var minimal = PastePlus.Core.Settings.SettingsCodec.Decode(
            PastePlus.Core.Settings.SettingsCodec.Parse("{\"schemaVersion\": 1}"u8.ToArray()));
        Assert.Equal(new PastePlus.Core.Settings.AppSettings(), minimal);
        Assert.Equal("none", minimal.ScreenshotBackdropPreset);
        Assert.Equal("none", minimal.ScreenshotWindowChrome);

        const string corruptPayload = """
        {
          "schemaVersion": 1,
          "screenshotStyle": "corrupt",
          "screenRecordSettings": 123,
          "historyLimits": [],
          "settingsGuidance": "bad",
          "customAgentDescriptors": "not-array",
          "agentEndpoints": 42,
          "quickActions": "bad"
        }
        """;
        var corruptDecoded = PastePlus.Core.Settings.SettingsCodec.Decode(
            PastePlus.Core.Settings.SettingsCodec.Parse(System.Text.Encoding.UTF8.GetBytes(corruptPayload)));
        Assert.Equal("none", corruptDecoded.ScreenshotBackdropPreset);
        Assert.Equal("none", corruptDecoded.ScreenshotWindowChrome);
        Assert.Empty(corruptDecoded.QuickActions);
        Assert.Empty(corruptDecoded.CustomAgentDescriptors);
        Assert.Empty(corruptDecoded.AgentEndpoints);

        var validQuickId = Guid.NewGuid();
        var lossyPayload = $$"""
        {
          "schemaVersion": 1,
          "futureRootPlugin": { "enabled": true },
          "screenshotStyle": {
            "futureInnerKey": 42,
            "backdropPreset": "unknownFutureBackdrop",
            "windowChrome": "unknownFutureChrome",
            "rectangleCornerRadius": 12
          },
          "quickActions": [
            { "id": "{{validQuickId:D}}", "action": "sendToPreferredAgent", "source": "image", "position": 3, "hotKey": { "keyCode": 0, "modifierFlags": 0 } },
            { "id": "{{Guid.NewGuid():D}}", "action": "unknownAction", "source": "all", "position": 1, "hotKey": { "keyCode": 0, "modifierFlags": 0 } },
            { "id": "{{Guid.NewGuid():D}}", "action": "paste", "source": "all", "position": 0, "hotKey": { "keyCode": 0, "modifierFlags": 0 } },
            { "id": "{{Guid.NewGuid():D}}", "action": "paste", "source": "all", "position": 6, "hotKey": { "keyCode": 0, "modifierFlags": 0 } },
            "corrupt"
          ],
          "customAgentDescriptors": [
            { "id": "agent-ok", "displayName": "Agent OK", "isBuiltIn": false, "isEnabled": true },
            { "id": "missing-name" },
            123
          ],
          "agentEndpoints": [
            { "id": "ep-ok", "name": "Local", "baseURL": "http://127.0.0.1:11434/v1", "modelIdentifier": "qwen2.5" },
            { "id": "ep-missing-url", "name": "Broken" },
            false
          ]
        }
        """;
        var originalJson = PastePlus.Core.Settings.SettingsCodec.Parse(System.Text.Encoding.UTF8.GetBytes(lossyPayload));
        var decodedLossy = PastePlus.Core.Settings.SettingsCodec.Decode(originalJson);
        Assert.Equal("none", decodedLossy.ScreenshotBackdropPreset);
        Assert.Equal("none", decodedLossy.ScreenshotWindowChrome);
        Assert.Equal(12.0, decodedLossy.ScreenshotRectangleCornerRadius);
        Assert.Single(decodedLossy.QuickActions);
        Assert.Equal(validQuickId, decodedLossy.QuickActions[0].Id);
        Assert.Single(decodedLossy.CustomAgentDescriptors);
        Assert.Equal("agent-ok", decodedLossy.CustomAgentDescriptors[0].Id);
        Assert.Single(decodedLossy.AgentEndpoints);
        Assert.Equal("ep-ok", decodedLossy.AgentEndpoints[0].Id);

        var updated = decodedLossy with
        {
            PreferredOutboundAgentID = "codex-cli",
            ScreenshotTranslationProviderID = "ep-ok",
            ScreenshotBackdropPreset = "badPreset",
            ScreenshotWindowChrome = "badChrome",
            QuickActions =
            [
                new PastePlus.Core.Settings.QuickActionBinding
                {
                    Action = PastePlus.Core.Settings.QuickAction.Paste,
                    Source = PastePlus.Core.Settings.QuickActionSource.All,
                    Position = 0,
                },
                new PastePlus.Core.Settings.QuickActionBinding
                {
                    Action = PastePlus.Core.Settings.QuickAction.Pin,
                    Source = PastePlus.Core.Settings.QuickActionSource.Favorites,
                    Position = 9,
                },
            ],
        };
        var saved = PastePlus.Core.Settings.SettingsCodec.Parse(
            PastePlus.Core.Settings.SettingsCodec.Encode(updated, originalJson));
        Assert.True(saved["futureRootPlugin"]!["enabled"]!.GetValue<bool>());
        Assert.Equal(42, saved["screenshotStyle"]!["futureInnerKey"]!.GetValue<int>());
        Assert.Equal("codex-cli", saved["preferredOutboundAgentID"]!.GetValue<string>());
        Assert.Equal("ep-ok", saved["screenshotTranslationProviderID"]!.GetValue<string>());
        Assert.Equal("none", saved["screenshotStyle"]!["backdropPreset"]!.GetValue<string>());
        Assert.Equal("none", saved["screenshotStyle"]!["windowChrome"]!.GetValue<string>());
        Assert.Equal(1, saved["quickActions"]![0]!["position"]!.GetValue<int>());
        Assert.Equal(5, saved["quickActions"]![1]!["position"]!.GetValue<int>());
    }
}
