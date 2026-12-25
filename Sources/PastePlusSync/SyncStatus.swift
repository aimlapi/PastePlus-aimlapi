import Foundation

public struct SyncPreferences: Sendable, Equatable {
    /// 本机的复制是否发给其他设备。
    public var sends: Bool
    /// 是否接收其他设备的复制。
    public var receives: Bool
    /// 不超过这个大小的内容自动接收，更大的要用户点一下。
    public var automaticLimit: Int64

    public init(sends: Bool = true, receives: Bool = true, automaticLimit: Int64 = 50 << 20) {
        self.sends = sends
        self.receives = receives
        self.automaticLimit = automaticLimit
    }
}

public struct SyncDeviceStatus: Sendable, Equatable, Identifiable {
    public enum Connection: Sendable, Equatable {
        case offline
        /// 那台设备说过它要停了：退出了应用，或者关了同步。
        case stopped
        /// 刚断开不久，正在重新连；或者刚才还连着，现在问它没有回音。
        case connecting
        case lan
        case tailscale
        /// 连着，但说不准走的是哪种网络，例如别的组网工具。
        case other

        public var isConnected: Bool {
            switch self {
            case .lan, .tailscale, .other: true
            case .offline, .stopped, .connecting: false
            }
        }
    }

    /// 能不能指定发给它。
    public enum Direct: Sendable, Equatable {
        /// 还没有连上，不知道。
        case unknown
        case ready
        /// 那台设备关了接收。
        case off
        /// 那台设备的版本太旧，不认识。
        case outdated
    }

    public let id: String
    public var name: String
    /// 颜色的编号。没有选过的，是自动分到的那一种。
    public var color: Int
    public var platform: SyncPlatform
    public var connection: Connection
    public var lastSeen: Date?
    public var direct = Direct.unknown

    /// 现在就能发给它。
    public var takesDeliveries: Bool { connection.isConnected && direct == .ready }
}

/// 需要用户处理的问题，一直显示到解决为止。
public enum SyncIssue: Sendable, Equatable {
    /// 本机被其他设备移出了同步。
    case removed
    /// 输入的恢复码已经更换。
    case outdatedCode
    /// macOS「本地网络」权限被拒绝。
    case localNetworkDenied
    case cannotListen
    /// 名单或钥匙存不进磁盘、钥匙串。这次运行期间照常同步，并且一直在重试。
    case cannotSave
}

public struct SyncStatus: Sendable, Equatable {
    public var isConfigured = false
    public var isRunning = false
    /// 用恢复码加入后，还没有连上过任何设备。
    public var isLookingForDevices = false
    public var deviceID = ""
    public var deviceName = ""
    public var deviceColor = 0
    public var devices: [SyncDeviceStatus] = []
    public var issues: [SyncIssue] = []
    public var port: UInt16?
    /// 其他设备手动添加本机时可以输入的地址。
    public var addresses: [String] = []

    public init() {}
}

/// 一次性的提示。
public enum SyncNotice: Sendable, Equatable {
    case deviceJoined(name: String)
    case deviceLeft(name: String)
    /// 通用剪贴板、远程桌面之类的工具也在搬运剪贴板。
    case anotherToolIsCarrying
    case sendingPaused
    case peerNeedsUpgrade(name: String)
}

public struct SyncClipSummary: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case text, image
        case files(names: [String], count: Int)
    }

    public let kind: Kind
    public let size: Int64
}

/// 太大、没有自动接收的内容，等用户决定。
public struct SyncOffer: Sendable, Equatable, Identifiable {
    public let id: SyncTimestamp
    public let origin: SyncClipOrigin
    public let summary: SyncClipSummary
}

public struct SyncTransferStatus: Sendable, Equatable, Identifiable {
    public enum Phase: Sendable, Equatable {
        case running
        /// 对方不在线，连上后继续。
        case waiting
        case finished
        case cancelled
        case failed(SyncError)
    }

    public let id: SyncTimestamp
    public let origin: SyncClipOrigin
    public let summary: SyncClipSummary
    public var completed: Int64
    /// 最近的速度。刚开始、或者没在传的时候说不准，是 nil。
    public var bytesPerSecond: Int64?
    public var phase: Phase
    /// 由用户点了「接收」。
    public let isRequested: Bool
    /// 另一台设备上的人指定发到这里来的。
    public var isDirect = false
}

/// 指定发给一台设备的内容，现在怎么样了。
public struct SyncDeliveryStatus: Sendable, Equatable, Identifiable {
    public enum Phase: Sendable, Equatable {
        case running
        /// 对方刚断开，连上后继续。
        case waiting
        /// 对方已经收全。
        case delivered
        /// 对方关了接收。
        case declined
        case cancelled
        case cancelledByPeer
        /// `.closed` 是对方不在线，`.sourceUnavailable` 是原文件变了或不在了。
        case failed(SyncError)
    }

    /// 发送时由界面层给的编号。
    public let id: UUID
    public let deviceID: String
    /// 要另外传的字节数。很小的内容一次就到，是 0。
    public var total: Int64 = 0
    public var completed: Int64 = 0
    public var bytesPerSecond: Int64?
    public var phase = Phase.running

    public init(id: UUID, deviceID: String) {
        (self.id, self.deviceID) = (id, deviceID)
    }
}

/// 正在等待配对的设备。
public struct SyncNearbyDevice: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let platform: SyncPlatform
}

public enum SyncPairingFailure: Sendable, Equatable {
    case cannotConnect
    case cancelledByPeer
    case expired
    /// 10 分钟内失败次数太多。
    case tooManyAttempts
    case connectionLost
}

public enum SyncPairingState: Sendable, Equatable {
    case idle
    /// 窗口已打开，等另一台设备来连。
    case hosting(until: Date)
    case connecting
    /// 两边核对 6 位数字。
    case verifying(digits: String, deviceName: String, platform: SyncPlatform, confirmed: Bool)
    case finished(deviceName: String)
    case failed(SyncPairingFailure)
}

public enum SyncEvent: Sendable {
    case status(SyncStatus)
    case notice(SyncNotice)
    case clip(SyncIncomingClip)
    case offer(SyncOffer)
    /// 有了更新的复制，或内容已经开始接收，之前的卡片可以收起。
    case offerWithdrawn(SyncTimestamp)
    case transfer(SyncTransferStatus)
    case delivery(SyncDeliveryStatus)
    case pairing(SyncPairingState)
    case nearby([SyncNearbyDevice])
}
