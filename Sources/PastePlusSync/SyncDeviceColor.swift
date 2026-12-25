/// 设备颜色。名单里只记编号，具体是什么颜色由界面决定。
public enum SyncDeviceColor {
    /// 可选的颜色数。界面上的第 8 种是灰色，留给已经不在名单里的设备。
    public static let count = 7

    /// 没有选过颜色的设备，按加入的先后各分一种还没人用的。名单相同，每台设备算出来的就相同。
    static func assign(to devices: [SyncDeviceRecord]) -> [String: Int] {
        var colors: [String: Int] = [:]
        for device in devices { colors[device.id] = device.color.map { ($0 % count + count) % count } }
        for device in devices.filter({ $0.color == nil }).sorted(by: { ($0.addedAt, $0.id) < ($1.addedAt, $1.id) }) {
            let used = Set(colors.values)
            colors[device.id] = (0..<count).first { !used.contains($0) } ?? colors.count % count
        }
        return colors
    }

    /// 本机的颜色还没定，或者和别的设备撞了，就换一种没人用的。不用换时返回 nil。
    /// 头一次连上别的设备就定下来，以后名单怎么变都不换。两台同时加入时，会各自挑中同一种，这时后加入的让开。
    /// 自动定的颜色，时间写成 1、2、3……，用户选的总能盖过它；用户选的不会被换掉。
    static func settle(_ own: SyncDeviceRecord, among others: [SyncDeviceRecord]) -> SyncDeviceRecord? {
        func isAutomatic(_ device: SyncDeviceRecord) -> Bool { (device.coloredAt ?? 0) < 1000 }
        if own.color != nil {
            // 设备比颜色还多时，撞色免不了。
            guard isAutomatic(own), others.count < count else { return nil }
            guard others.contains(where: {
                $0.color == own.color && isAutomatic($0) && ($0.addedAt, $0.id) < (own.addedAt, own.id)
            }) else { return nil }
        }
        var settled = own
        settled.color = nil
        settled.color = assign(to: [settled] + others)[own.id]
        settled.coloredAt = (own.coloredAt ?? 0) + 1
        return settled
    }
}
