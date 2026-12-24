import Foundation

// MARK: - Settings

/// How far auto zoom may push in. Applies to MP4 exports only.
public enum ScreenRecordAutoZoomIntensity: String, Codable, Sendable, CaseIterable, Equatable {
    case light
    case standard
    case strong

    public var displayName: String {
        switch self {
        case .light: return L("远", "Far")
        case .standard: return L("标准", "Normal")
        case .strong: return L("近", "Close")
        }
    }

    /// Upper bound for the zoom scale; the actual scale also adapts to click spread.
    public var maxScale: Double {
        switch self {
        case .light: return 1.5
        case .standard: return 1.8
        case .strong: return 2.2
        }
    }
}

/// How quickly the camera lets go once the user stops interacting.
public enum ScreenRecordAutoZoomSensitivity: String, Codable, Sendable, CaseIterable, Equatable {
    case low
    case standard
    case high

    public var displayName: String {
        switch self {
        case .low: return L("低", "Low")
        case .standard: return L("标准", "Normal")
        case .high: return L("高", "High")
        }
    }

    /// Timing knobs for this level; `.standard` is exactly `Tuning.default`.
    public var tuning: ScreenRecordAutoZoom.Tuning {
        var tuning = ScreenRecordAutoZoom.Tuning.default
        switch self {
        case .low:
            tuning.hold = 2.0
            tuning.clusterGap = 3.0
            tuning.connectGap = 1.8
            tuning.minShotDuration = 2.0
        case .standard:
            break
        case .high:
            tuning.hold = 0.6
            tuning.clusterGap = 1.2
            tuning.connectGap = 0.8
            tuning.minShotDuration = 1.2
        }
        return tuning
    }
}

// MARK: - Telemetry

/// Cursor position normalized to the recording selection (0…1, top-left origin).
/// Values outside 0…1 mean the cursor was outside the recorded region.
public struct ScreenRecordCursorSample: Equatable, Sendable {
    public var time: TimeInterval
    public var x: Double
    public var y: Double

    public init(time: TimeInterval, x: Double, y: Double) {
        self.time = time
        self.x = x
        self.y = y
    }

    public var isInsideSelection: Bool {
        (0...1).contains(x) && (0...1).contains(y)
    }
}

public enum ScreenRecordInputEventKind: String, Equatable, Sendable {
    case mouseDown
    case mouseUp
    case scroll
    /// Only the timestamp is kept; key contents are never recorded.
    case keyDown
}

public struct ScreenRecordInputEvent: Equatable, Sendable {
    public var time: TimeInterval
    public var kind: ScreenRecordInputEventKind
    /// Normalized selection coordinates of the cursor when the event fired.
    public var x: Double
    public var y: Double
    public var button: ScreenRecordClickButton?

    public init(
        time: TimeInterval,
        kind: ScreenRecordInputEventKind,
        x: Double,
        y: Double,
        button: ScreenRecordClickButton? = nil
    ) {
        self.time = time
        self.kind = kind
        self.x = x
        self.y = y
        self.button = button
    }

    public var isInsideSelection: Bool {
        (0...1).contains(x) && (0...1).contains(y)
    }
}

/// Mouse / keyboard telemetry captured alongside a region recording.
/// Times are seconds since the first video frame (same clock as the encoder).
public struct ScreenRecordTelemetry: Equatable, Sendable {
    public var cursor: [ScreenRecordCursorSample]
    public var events: [ScreenRecordInputEvent]
    public var duration: TimeInterval
    /// Selection size in points.
    public var selectionWidth: Double
    public var selectionHeight: Double

    public init(
        cursor: [ScreenRecordCursorSample],
        events: [ScreenRecordInputEvent],
        duration: TimeInterval,
        selectionWidth: Double,
        selectionHeight: Double
    ) {
        self.cursor = cursor
        self.events = events
        self.duration = duration
        self.selectionWidth = selectionWidth
        self.selectionHeight = selectionHeight
    }

    /// Re-times samples so `offset` becomes time zero (e.g. the first encoded frame),
    /// dropping anything before it, and sets the new duration.
    public func retimed(startingAt offset: TimeInterval, duration: TimeInterval) -> ScreenRecordTelemetry {
        ScreenRecordTelemetry(
            cursor: cursor.compactMap { sample in
                let time = sample.time - offset
                guard time >= 0, time <= duration else { return nil }
                return ScreenRecordCursorSample(time: time, x: sample.x, y: sample.y)
            },
            events: events.compactMap { event in
                var shifted = event
                shifted.time -= offset
                return shifted.time >= 0 && shifted.time <= duration ? shifted : nil
            },
            duration: duration,
            selectionWidth: selectionWidth,
            selectionHeight: selectionHeight
        )
    }
}

// MARK: - Plan

/// One zoomed-in shot. Adjacent shots are joined (`end == next.start`) and pan instead of
/// zooming out and back in.
public struct ScreenRecordZoomShot: Equatable, Sendable {
    public var start: TimeInterval
    public var end: TimeInterval
    /// Time of the first interaction; cursor follow only kicks in after this.
    public var anchorTime: TimeInterval
    public var centerX: Double
    public var centerY: Double
    public var scale: Double

    public init(
        start: TimeInterval,
        end: TimeInterval,
        anchorTime: TimeInterval,
        centerX: Double,
        centerY: Double,
        scale: Double
    ) {
        self.start = start
        self.end = end
        self.anchorTime = anchorTime
        self.centerX = centerX
        self.centerY = centerY
        self.scale = scale
    }
}

/// Camera state for one output frame. `scale == 1` means the full selection is visible;
/// the center is in normalized selection coordinates (top-left origin).
public struct ScreenRecordCameraKeyframe: Equatable, Sendable {
    public var time: TimeInterval
    public var scale: Double
    public var centerX: Double
    public var centerY: Double

    public static func identity(at time: TimeInterval) -> ScreenRecordCameraKeyframe {
        ScreenRecordCameraKeyframe(time: time, scale: 1, centerX: 0.5, centerY: 0.5)
    }

    public init(time: TimeInterval, scale: Double, centerX: Double, centerY: Double) {
        self.time = time
        self.scale = scale
        self.centerX = centerX
        self.centerY = centerY
    }

    /// Visible part of the source, normalized and top-left based.
    public var visibleRect: (x: Double, y: Double, width: Double, height: Double) {
        let span = 1 / max(scale, 1)
        return (centerX - span / 2, centerY - span / 2, span, span)
    }
}

/// Per-frame camera samples at a fixed frame rate.
public struct ScreenRecordCameraTrack: Equatable, Sendable {
    public var framesPerSecond: Int
    public var keyframes: [ScreenRecordCameraKeyframe]

    public init(framesPerSecond: Int, keyframes: [ScreenRecordCameraKeyframe]) {
        self.framesPerSecond = max(framesPerSecond, 1)
        self.keyframes = keyframes
    }

    /// Linearly interpolated camera at `time`; identity when the track is empty.
    public func sample(at time: TimeInterval) -> ScreenRecordCameraKeyframe {
        guard let first = keyframes.first, let last = keyframes.last else {
            return .identity(at: time)
        }
        if time <= first.time { return first }
        if time >= last.time { return last }
        let position = time * Double(framesPerSecond)
        let lower = min(max(Int(position.rounded(.down)), 0), keyframes.count - 1)
        let upper = min(lower + 1, keyframes.count - 1)
        let a = keyframes[lower]
        let b = keyframes[upper]
        let span = b.time - a.time
        let t = span > 0 ? min(max((time - a.time) / span, 0), 1) : 0
        return ScreenRecordCameraKeyframe(
            time: time,
            scale: a.scale + (b.scale - a.scale) * t,
            centerX: a.centerX + (b.centerX - a.centerX) * t,
            centerY: a.centerY + (b.centerY - a.centerY) * t
        )
    }
}

public struct ScreenRecordAutoZoomPlan: Equatable, Sendable {
    public var shots: [ScreenRecordZoomShot]
    public var track: ScreenRecordCameraTrack

    public init(shots: [ScreenRecordZoomShot], track: ScreenRecordCameraTrack) {
        self.shots = shots
        self.track = track
    }

    /// True when the plan never zooms, so the original recording can be exported as-is.
    public var isIdentity: Bool { shots.isEmpty }

    /// Compact one-line description for the diagnostic log.
    public var summary: String {
        guard !shots.isEmpty else { return "shots=0" }
        let list = shots.map {
            String(
                format: "%.2f-%.2f x%.2f @(%.2f,%.2f)",
                $0.start, $0.end, $0.scale, $0.centerX, $0.centerY
            )
        }
        return "shots=\(shots.count) frames=\(track.keyframes.count) [\(list.joined(separator: "; "))]"
    }
}

// MARK: - Planner

public enum ScreenRecordAutoZoom {
    public struct Tuning: Equatable, Sendable {
        /// Selections whose short edge is below this (points) are not zoomed.
        public var minSelectionEdge: Double = 360
        /// The zoomed view never shows fewer points than this along its short edge.
        public var minVisiblePoints: Double = 240
        public var minScale: Double = 1.4
        /// Interactions closer than this (seconds) can share a shot.
        public var clusterGap: TimeInterval = 2.0
        /// Margin around the interaction bounding box, normalized.
        public var focusMargin: Double = 0.08
        /// Zoom starts this long before the first interaction so the camera has landed by then.
        public var leadIn: TimeInterval = 0.7
        /// Shot stays this long after the last interaction.
        public var hold: TimeInterval = 1.2
        public var minShotDuration: TimeInterval = 1.5
        /// Shots closer than this are joined into one continuous pan.
        public var connectGap: TimeInterval = 1.2
        /// Mouse-down → mouse-up distance that counts as a drag, normalized.
        public var dragDistance: Double = 0.03
        /// A scroll burst at least this long ends the current shot.
        public var scrollBurstDuration: TimeInterval = 1.0
        /// Scroll events further apart than this belong to different bursts.
        public var scrollBurstGap: TimeInterval = 0.3
        /// Cursor follow keeps the cursor inside the view inset by this fraction.
        public var safeZoneInset: Double = 0.25
        /// Camera moves between shots run on a fixed clock so they land exactly on time.
        public var zoomInDuration: TimeInterval = 0.7
        public var zoomOutDuration: TimeInterval = 0.8
        /// Pan duration grows with distance, measured in visible view widths.
        public var panBaseDuration: TimeInterval = 0.45
        public var panDurationPerView: TimeInterval = 0.25
        public var maxPanDuration: TimeInterval = 1.0
        /// Moves are compressed to land on time, but never shorter than this.
        public var minMoveDuration: TimeInterval = 0.35
        /// Pans longer than this many view widths pull back mid-way to keep orientation.
        public var panHopThreshold: Double = 1.0
        /// Critically damped spring for cursor follow inside a shot (~4.7/ω s to settle).
        public var followStiffness: Double = 4.0

        public static let `default` = Tuning()

        public init() {}
    }

    public static func plan(
        telemetry: ScreenRecordTelemetry,
        intensity: ScreenRecordAutoZoomIntensity,
        framesPerSecond: Int,
        tuning: Tuning = .default
    ) -> ScreenRecordAutoZoomPlan {
        let shots = shots(telemetry: telemetry, intensity: intensity, tuning: tuning)
        let track = cameraTrack(
            telemetry: telemetry,
            shots: shots,
            framesPerSecond: framesPerSecond,
            tuning: tuning
        )
        return ScreenRecordAutoZoomPlan(shots: shots, track: track)
    }

    /// Highest scale allowed for this selection and intensity, or nil when auto zoom should
    /// not run at all (selection too small or degenerate).
    public static func effectiveMaxScale(
        selectionWidth: Double,
        selectionHeight: Double,
        intensity: ScreenRecordAutoZoomIntensity,
        tuning: Tuning = .default
    ) -> Double? {
        let shortEdge = min(selectionWidth, selectionHeight)
        guard shortEdge.isFinite, shortEdge >= tuning.minSelectionEdge else { return nil }
        let limit = min(intensity.maxScale, shortEdge / tuning.minVisiblePoints)
        return limit >= tuning.minScale ? limit : nil
    }

    // MARK: Shots

    private struct Attention {
        var start: TimeInterval
        var end: TimeInterval
        var minX: Double
        var minY: Double
        var maxX: Double
        var maxY: Double
    }

    private struct Cluster {
        var first: TimeInterval
        var last: TimeInterval
        var minX: Double
        var minY: Double
        var maxX: Double
        var maxY: Double
    }

    public static func shots(
        telemetry: ScreenRecordTelemetry,
        intensity: ScreenRecordAutoZoomIntensity,
        tuning: Tuning = .default
    ) -> [ScreenRecordZoomShot] {
        let duration = telemetry.duration
        guard duration.isFinite, duration > 0,
              let maxScale = effectiveMaxScale(
                selectionWidth: telemetry.selectionWidth,
                selectionHeight: telemetry.selectionHeight,
                intensity: intensity,
                tuning: tuning
              ) else {
            return []
        }

        let events = telemetry.events
            .filter { $0.time.isFinite && $0.x.isFinite && $0.y.isFinite }
            .stableSorted { $0.time < $1.time }
        let attentions = attentionPoints(events: events, duration: duration, tuning: tuning)
        guard !attentions.isEmpty else { return [] }
        let scrollBursts = scrollBurstStarts(events: events, tuning: tuning)
        let keyTimes = events.filter { $0.kind == .keyDown }.map(\.time)

        // Widest interaction box a single shot may cover at the minimum zoom.
        let maxSpan = 1 / tuning.minScale - tuning.focusMargin * 2

        var clusters: [Cluster] = []
        var current: Cluster?
        var keyIndex = 0

        func extendWithTyping(_ cluster: inout Cluster, until limit: TimeInterval) {
            while keyIndex < keyTimes.count, keyTimes[keyIndex] < limit {
                let time = keyTimes[keyIndex]
                if time >= cluster.last,
                   time - cluster.last <= tuning.clusterGap,
                   !scrollBursts.contains(where: { $0 > cluster.last && $0 <= time }) {
                    cluster.last = time
                }
                keyIndex += 1
            }
        }

        for attention in attentions {
            if var open = current {
                extendWithTyping(&open, until: attention.start)
                let minX = min(open.minX, attention.minX)
                let minY = min(open.minY, attention.minY)
                let maxX = max(open.maxX, attention.maxX)
                let maxY = max(open.maxY, attention.maxY)
                let closeInTime = attention.start - open.last <= tuning.clusterGap
                let fitsInView = maxX - minX <= maxSpan && maxY - minY <= maxSpan
                let interruptedByScroll = scrollBursts.contains {
                    $0 > open.last && $0 <= attention.start
                }
                if closeInTime, fitsInView, !interruptedByScroll {
                    open.last = max(open.last, attention.end)
                    open.minX = minX
                    open.minY = minY
                    open.maxX = maxX
                    open.maxY = maxY
                    current = open
                    continue
                }
                clusters.append(open)
            }
            current = Cluster(
                first: attention.start,
                last: attention.end,
                minX: attention.minX,
                minY: attention.minY,
                maxX: attention.maxX,
                maxY: attention.maxY
            )
        }
        if var open = current {
            extendWithTyping(&open, until: .infinity)
            clusters.append(open)
        }

        var shots: [ScreenRecordZoomShot] = clusters.map { cluster in
            let width = cluster.maxX - cluster.minX + tuning.focusMargin * 2
            let height = cluster.maxY - cluster.minY + tuning.focusMargin * 2
            let fitScale = 1 / max(width, height)
            let scale = min(max(fitScale, tuning.minScale), maxScale)
            let center = clampCenter(
                x: (cluster.minX + cluster.maxX) / 2,
                y: (cluster.minY + cluster.maxY) / 2,
                scale: scale
            )
            let start = max(0, cluster.first - tuning.leadIn)
            var end = min(duration, max(cluster.last + tuning.hold, start + tuning.minShotDuration))
            // A long scroll moves the content under the camera; zoom back out when it starts.
            if let scroll = scrollBursts.first(where: { $0 > cluster.last && $0 < end }) {
                end = scroll
            }
            return ScreenRecordZoomShot(
                start: start,
                end: end,
                anchorTime: cluster.first,
                centerX: center.x,
                centerY: center.y,
                scale: scale
            )
        }

        // Resolve overlaps and join close shots so the camera pans instead of pumping.
        for index in shots.indices.dropFirst() {
            let previous = shots[index - 1]
            var next = shots[index]
            if next.start < previous.end {
                // Switch as early as the next shot wants (its lead-in), but not before the
                // previous shot's last interaction.
                let boundary = min(
                    max(next.start, clusters[index - 1].last),
                    next.anchorTime
                )
                shots[index - 1].end = boundary
                next.start = boundary
            } else if next.start - previous.end < tuning.connectGap {
                shots[index - 1].end = next.start
            }
            shots[index] = next
        }
        return shots.filter { $0.end > $0.start }
    }

    private static func attentionPoints(
        events: [ScreenRecordInputEvent],
        duration: TimeInterval,
        tuning: Tuning
    ) -> [Attention] {
        var result: [Attention] = []
        for (index, event) in events.enumerated() {
            guard event.kind == .mouseDown,
                  event.isInsideSelection,
                  event.time >= 0,
                  event.time <= duration else { continue }
            let release = events[(index + 1)...].first {
                $0.kind == .mouseUp && $0.button == event.button && $0.time - event.time <= 3
            }
            if let release,
               hypot(release.x - event.x, release.y - event.y) >= tuning.dragDistance {
                let endX = min(max(release.x, 0), 1)
                let endY = min(max(release.y, 0), 1)
                result.append(Attention(
                    start: event.time,
                    end: min(release.time, duration),
                    minX: min(event.x, endX),
                    minY: min(event.y, endY),
                    maxX: max(event.x, endX),
                    maxY: max(event.y, endY)
                ))
            } else {
                result.append(Attention(
                    start: event.time,
                    end: event.time,
                    minX: event.x,
                    minY: event.y,
                    maxX: event.x,
                    maxY: event.y
                ))
            }
        }
        return result
    }

    /// Start times of scroll bursts long enough to end a shot.
    private static func scrollBurstStarts(
        events: [ScreenRecordInputEvent],
        tuning: Tuning
    ) -> [TimeInterval] {
        var starts: [TimeInterval] = []
        var burstStart: TimeInterval?
        var lastScroll: TimeInterval = -.infinity
        func flush() {
            if let start = burstStart, lastScroll - start >= tuning.scrollBurstDuration {
                starts.append(start)
            }
        }
        for event in events where event.kind == .scroll {
            if burstStart == nil || event.time - lastScroll > tuning.scrollBurstGap {
                flush()
                burstStart = event.time
            }
            lastScroll = event.time
        }
        flush()
        return starts
    }

    // MARK: Camera

    /// Keeps a view of the given scale inside the selection.
    public static func clampCenter(x: Double, y: Double, scale: Double) -> (x: Double, y: Double) {
        let half = 1 / (2 * max(scale, 1))
        return (min(max(x, half), 1 - half), min(max(y, half), 1 - half))
    }

    /// Camera move between two states: eased position and log-scale, with an optional
    /// pull-back ("hop") for long pans.
    private struct Move {
        var from: (scale: Double, x: Double, y: Double)
        var to: (scale: Double, x: Double, y: Double)
        var start: TimeInterval
        var duration: TimeInterval
        var hop: Double

        func state(at time: TimeInterval) -> (scale: Double, x: Double, y: Double)? {
            let raw = (time - start) / max(duration, 0.001)
            guard raw < 1 else { return nil }
            let e = cameraEase(max(raw, 0))
            let logScale = log(from.scale) + (log(to.scale) - log(from.scale)) * e - hop * sin(.pi * e)
            return (
                exp(logScale),
                from.x + (to.x - from.x) * e,
                from.y + (to.y - from.y) * e
            )
        }
    }

    public static func cameraTrack(
        telemetry: ScreenRecordTelemetry,
        shots: [ScreenRecordZoomShot],
        framesPerSecond: Int,
        tuning: Tuning = .default
    ) -> ScreenRecordCameraTrack {
        let fps = max(framesPerSecond, 1)
        guard !shots.isEmpty, telemetry.duration > 0 else {
            return ScreenRecordCameraTrack(framesPerSecond: fps, keyframes: [])
        }
        let dt = 1 / Double(fps)
        let frameCount = Int((telemetry.duration * Double(fps)).rounded(.up)) + 1
        let cursor = telemetry.cursor
            .filter { $0.time.isFinite && $0.x.isFinite && $0.y.isFinite }
            .stableSorted { $0.time < $1.time }

        var camera = (scale: 1.0, x: 0.5, y: 0.5)
        var move: Move?
        var followTarget = (x: 0.5, y: 0.5)
        var followX = Spring(value: 0.5)
        var followY = Spring(value: 0.5)
        var activeShot: Int?
        var shotIndex = 0
        var cursorIndex = 0
        var keyframes: [ScreenRecordCameraKeyframe] = []
        keyframes.reserveCapacity(frameCount)

        for frame in 0..<frameCount {
            let time = min(Double(frame) * dt, telemetry.duration)
            while shotIndex < shots.count, shots[shotIndex].end <= time {
                shotIndex += 1
            }
            let shot = shotIndex < shots.count && shots[shotIndex].start <= time
                ? shotIndex : nil

            if shot != activeShot {
                // New target: zoom in, pan to the next shot, or zoom back out (holding the
                // center; clamping slides it home as the view widens).
                let target = shot.map { (shots[$0].scale, shots[$0].centerX, shots[$0].centerY) }
                    ?? (1.0, camera.x, camera.y)
                move = makeMove(
                    from: camera,
                    to: target,
                    at: time,
                    landBy: shot.map { shots[$0].anchorTime },
                    zoomingIn: activeShot == nil,
                    tuning: tuning
                )
                followTarget = (target.1, target.2)
                activeShot = shot
            }

            if let state = move?.state(at: time) {
                camera = state
            } else {
                if let finished = move {
                    camera = finished.to
                    followX.pin(camera.x)
                    followY.pin(camera.y)
                    move = nil
                }
                // Settled inside a shot: drift gently to keep the cursor in view.
                if let shot, time >= shots[shot].anchorTime,
                   let position = monotonicCursorPosition(in: cursor, index: &cursorIndex, at: time) {
                    followTarget = follow(
                        center: followTarget,
                        cursor: position,
                        scale: camera.scale,
                        inset: tuning.safeZoneInset
                    )
                    followX.step(toward: followTarget.x, stiffness: tuning.followStiffness, dt: dt)
                    followY.step(toward: followTarget.y, stiffness: tuning.followStiffness, dt: dt)
                    camera.x = followX.value
                    camera.y = followY.value
                }
            }

            camera.scale = max(1, camera.scale)
            let clamped = clampCenter(x: camera.x, y: camera.y, scale: camera.scale)
            if clamped.x != camera.x { followX.pin(clamped.x) }
            if clamped.y != camera.y { followY.pin(clamped.y) }
            camera.x = clamped.x
            camera.y = clamped.y
            keyframes.append(ScreenRecordCameraKeyframe(
                time: time,
                scale: camera.scale,
                centerX: camera.x,
                centerY: camera.y
            ))
        }
        return ScreenRecordCameraTrack(framesPerSecond: fps, keyframes: keyframes)
    }

    private static func makeMove(
        from: (scale: Double, x: Double, y: Double),
        to: (scale: Double, x: Double, y: Double),
        at time: TimeInterval,
        landBy deadline: TimeInterval?,
        zoomingIn: Bool,
        tuning: Tuning
    ) -> Move {
        var duration: TimeInterval
        var hop = 0.0
        if to.scale <= 1.0001 {
            duration = tuning.zoomOutDuration
        } else if zoomingIn || from.scale <= 1.0001 {
            duration = tuning.zoomInDuration
        } else {
            let distance = hypot(to.x - from.x, to.y - from.y)
            let tighter = min(from.scale, to.scale)
            let views = distance * tighter
            duration = min(
                tuning.panBaseDuration + tuning.panDurationPerView * views,
                tuning.maxPanDuration
            )
            if views > tuning.panHopThreshold {
                // Pull back toward a view fitting both ends so viewers see where the camera
                // travels; at most half the zoom (in log space) so it still reads as a pan.
                let midScale = max(1, min(1 / (distance + 1 / max(from.scale, to.scale)), tighter))
                hop = min(max(0, log(tighter) - log(midScale)), log(tighter) / 2)
            }
        }
        // Land by the shot's first interaction when there is time; never rush below the floor.
        if let deadline {
            duration = min(duration, max(deadline - time, tuning.minMoveDuration))
        }
        return Move(from: from, to: to, start: time, duration: duration, hop: hop)
    }

    /// Camera easing: cubic-bezier(0.35, 0, 0.15, 1). A short soft start avoids a whole-frame
    /// jolt, a quick middle covers distance, and a long settle lands gently on the target.
    public static func cameraEase(_ t: Double) -> Double {
        cubicBezier(x1: 0.35, y1: 0, x2: 0.15, y2: 1, t: t)
    }

    static func cubicBezier(x1: Double, y1: Double, x2: Double, y2: Double, t: Double) -> Double {
        let x = min(max(t, 0), 1)
        func sample(_ a: Double, _ b: Double, _ u: Double) -> Double {
            let v = 1 - u
            return 3 * a * v * v * u + 3 * b * v * u * u + u * u * u
        }
        // x(u) is monotonic for 0 ≤ x1, x2 ≤ 1, so bisection always converges.
        var low = 0.0
        var high = 1.0
        var u = x
        for _ in 0..<40 {
            let current = sample(x1, x2, u)
            if abs(current - x) < 1e-7 { break }
            if current < x { low = u } else { high = u }
            u = (low + high) / 2
        }
        return sample(y1, y2, u)
    }

    /// Moves the center just enough to bring the cursor back inside the safe zone.
    static func follow(
        center: (x: Double, y: Double),
        cursor: (x: Double, y: Double),
        scale: Double,
        inset: Double
    ) -> (x: Double, y: Double) {
        let span = 1 / max(scale, 1)
        let reach = span / 2 - span * min(max(inset, 0), 0.49)
        var x = center.x
        var y = center.y
        if cursor.x < x - reach { x = cursor.x + reach }
        if cursor.x > x + reach { x = cursor.x - reach }
        if cursor.y < y - reach { y = cursor.y + reach }
        if cursor.y > y + reach { y = cursor.y - reach }
        return clampCenter(x: x, y: y, scale: scale)
    }

    /// Advances `index` monotonically across sorted cursor samples and returns interpolated position.
    private static func monotonicCursorPosition(
        in samples: [ScreenRecordCursorSample],
        index: inout Int,
        at time: TimeInterval
    ) -> (x: Double, y: Double)? {
        guard !samples.isEmpty else { return nil }
        while index < samples.count, samples[index].time < time {
            index += 1
        }
        let after = index < samples.count ? samples[index] : nil
        let before = index > 0 ? samples[index - 1] : nil
        switch (before, after) {
        case let (b?, a?) where a.time > b.time:
            guard b.isInsideSelection, a.isInsideSelection else { return nil }
            let t = (time - b.time) / (a.time - b.time)
            return (b.x + (a.x - b.x) * t, b.y + (a.y - b.y) * t)
        case let (b?, _):
            guard b.isInsideSelection else { return nil }
            return (b.x, b.y)
        case let (_, a?):
            guard a.isInsideSelection else { return nil }
            return (a.x, a.y)
        default:
            return nil
        }
    }

    /// Critically damped spring (exact solution, stable for any step).
    struct Spring {
        var value: Double
        var velocity: Double = 0

        mutating func step(toward target: Double, stiffness omega: Double, dt: Double) {
            let delta = value - target
            let decay = exp(-omega * dt)
            let temp = (velocity + omega * delta) * dt
            value = target + (delta + temp) * decay
            velocity = (velocity - omega * temp) * decay
        }

        mutating func pin(_ newValue: Double) {
            value = newValue
            velocity = 0
        }
    }
}
