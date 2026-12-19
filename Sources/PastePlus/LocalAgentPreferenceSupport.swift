import PastePlusCore
import SwiftUI

extension LocalAgentReasoningEffort {
    var displayName: String {
        switch self {
        case .low: return L("低", "Low")
        case .medium: return L("中", "Medium")
        case .high: return L("高", "High")
        case .xhigh: return L("很高", "Extra High")
        case .max: return L("最高", "Max")
        }
    }
}

enum LocalAgentPreferenceDisplay {
    static let followCLIDefault = L("跟随 CLI 默认", "CLI Default")

    static func effortName(_ raw: String) -> String {
        LocalAgentReasoningEffort(rawValue: raw)?.displayName ?? followCLIDefault
    }

    static func modelName(_ raw: String, options: [LocalAgentModelOption]) -> String {
        guard !raw.isEmpty else { return followCLIDefault }
        return options.first(where: { $0.id == raw })?.displayName ?? raw
    }

    /// 保证当前已保存但不在列表中的模型（例如手动填写过的值）仍可显示与选中。
    static func modelChoices(current: String, options: [LocalAgentModelOption]) -> [LocalAgentModelOption] {
        guard !current.isEmpty, !options.contains(where: { $0.id == current }) else { return options }
        return options + [LocalAgentModelOption(id: current, displayName: current)]
    }
}

extension AppState {
    /// 首次拿到某个 CLI 的模型列表且用户从未配置过时，写入推荐的轻量默认模型。
    func applySuggestedLocalAgentModelIfNeeded(agentID: String, options: [LocalAgentModelOption]) {
        guard !settings.localAgentCLIPreferences.contains(where: { $0.agentID == agentID }),
              let suggested = LocalAgentCLIPreference.suggestedDefaultModel(agentID: agentID, options: options) else {
            return
        }
        updateLocalAgentCLIPreference(agentID: agentID) { $0.model = suggested }
    }

    func updateLocalAgentCLIPreference(agentID: String, _ mutate: (inout LocalAgentCLIPreference) -> Void) {
        updateSettings { settings in
            var preference = LocalAgentCLIPreference.preference(for: agentID, in: settings.localAgentCLIPreferences)
            mutate(&preference)
            settings.localAgentCLIPreferences = LocalAgentCLIPreference.upserting(
                LocalAgentCLIPreference(agentID: agentID, model: preference.model, effort: preference.effort),
                into: settings.localAgentCLIPreferences
            )
        }
    }
}
