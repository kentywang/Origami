// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// The way three fingers travelled, as the hand sees it: `up` is away from
/// the user.
enum SwipeDirection: String, Equatable, CaseIterable {
    case left, right, up, down
}

/// Recognises a three-finger swipe in a stream of trackpad frames.
///
/// A swipe is three fingers that land together and then travel the same way.
/// The rules exist to keep it apart from the move and resize gestures:
///
///  * The three fingers must all be down within a moment of the first one,
///    and none may have travelled far before the last one lands. A move or a
///    resize that picks up a third contact along the way (a resting thumb,
///    the edge of a palm) therefore never turns into a swipe.
///  * Every finger must travel in the direction of the swipe. Three fingers
///    spreading or closing are not a swipe.
///  * The travel must be clearly horizontal or clearly vertical.
///  * One swipe fires once. Nothing more is recognised until every finger
///    has lifted.
///  * Fingers that were already down when the modifier keys were pressed do
///    not count.
///
/// Pure value type; no clocks other than the timestamps on the frames.
struct SwipeRecognizer {
    struct Configuration: Equatable {
        var fingerCount = 3
        /// Millimetres the fingers must travel, on average, to count.
        var minimumTravel: CGFloat = 12
        /// How many times further the fingers must travel along the swipe
        /// than across it.
        var dominance: CGFloat = 2
        /// The travel must happen within this long. Fingers that drift more
        /// slowly are measured afresh, so resting and then swiping works.
        var maximumDuration: TimeInterval = 0.6
        /// All fingers must be down this soon after the first.
        var landingWindow: TimeInterval = 0.25
        /// Millimetres a finger may travel before the last finger lands.
        var maximumLandingTravel: CGFloat = 4
        /// Share of `minimumTravel` that each finger must cover on its own.
        var fingerAgreement: CGFloat = 0.5
        /// Touches lighter than this are treated as hovering and ignored.
        var minimumTouchSize: CGFloat = 0.05
        /// A device that has fingers down but has been silent this long (it
        /// was unplugged mid-touch) is forgotten.
        var ownerTimeout: TimeInterval = 0.5
    }

    private enum Phase {
        /// No fingers down.
        case idle
        /// Fingers are arriving. `origins` is where each first touched.
        case landing(since: TimeInterval, origins: [Int: CGPoint])
        /// All fingers are down and being measured from `origins`.
        case tracking(since: TimeInterval, origins: [Int: CGPoint])
        /// A swipe fired. Waiting for every finger to lift.
        case fired
        /// This contact cannot become a swipe. Waiting for every finger to lift.
        case spoiled
    }

    var configuration: Configuration

    private var phase = Phase.idle
    private var device: Int?
    private var lastSeen: TimeInterval = 0

    init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// A swipe fired and its fingers are still down. Whatever they do next
    /// belongs to that swipe and must not start another gesture.
    var isLatched: Bool {
        if case .fired = phase { return true }
        return false
    }

    /// Forget everything. The next touch starts from scratch.
    mutating func reset() {
        phase = .idle
        device = nil
    }

    /// Returns a direction on the one frame where a swipe is recognised.
    mutating func process(_ frame: TouchFrame, armed: Bool) -> SwipeDirection? {
        if let owner = device, owner != frame.deviceID {
            if abs(frame.timestamp - lastSeen) < configuration.ownerTimeout { return nil }
            reset()
        }

        let touches = frame.touches.filter { $0.size >= configuration.minimumTouchSize }
        guard !touches.isEmpty else {
            reset()
            return nil
        }
        device = frame.deviceID
        lastSeen = frame.timestamp

        guard armed else {
            phase = .spoiled
            return nil
        }

        let positions = Dictionary(touches.map { ($0.id, $0.position) }, uniquingKeysWith: { first, _ in first })
        let now = frame.timestamp

        switch phase {
        case .fired, .spoiled:
            return nil

        case .idle:
            phase = landed(since: now, origins: [:], positions: positions, now: now, surface: frame.surfaceSize)
            return nil

        case .landing(let since, let origins):
            phase = landed(since: since, origins: origins, positions: positions, now: now, surface: frame.surfaceSize)
            return nil

        case .tracking(let since, let origins):
            guard Set(positions.keys) == Set(origins.keys) else {
                phase = .spoiled
                return nil
            }
            return track(since: since, origins: origins, positions: positions, now: now, surface: frame.surfaceSize)
        }
    }

    // MARK: - Phases

    private func landed(since: TimeInterval,
                        origins: [Int: CGPoint],
                        positions: [Int: CGPoint],
                        now: TimeInterval,
                        surface: CGSize) -> Phase {
        // A finger that has already lifted again, too many fingers, or
        // fingers that arrive late: not a swipe.
        guard origins.keys.allSatisfy({ positions[$0] != nil }),
              positions.count <= configuration.fingerCount,
              now - since <= configuration.landingWindow else {
            return .spoiled
        }
        var known = origins
        for (id, position) in positions {
            guard let origin = known[id] else {
                known[id] = position
                continue
            }
            let travel = hypot((position.x - origin.x) * surface.width, (position.y - origin.y) * surface.height)
            if travel > configuration.maximumLandingTravel { return .spoiled }
        }
        if positions.count == configuration.fingerCount {
            return .tracking(since: now, origins: positions)
        }
        return .landing(since: since, origins: known)
    }

    private mutating func track(since: TimeInterval,
                                origins: [Int: CGPoint],
                                positions: [Int: CGPoint],
                                now: TimeInterval,
                                surface: CGSize) -> SwipeDirection? {
        // Millimetres travelled by each finger, and on average.
        var travels: [CGPoint] = []
        var mean = CGPoint.zero
        for (id, position) in positions {
            guard let origin = origins[id] else { continue }
            let travel = CGPoint(x: (position.x - origin.x) * surface.width,
                                 y: (position.y - origin.y) * surface.height)
            travels.append(travel)
            mean.x += travel.x
            mean.y += travel.y
        }
        guard !travels.isEmpty else {
            phase = .spoiled
            return nil
        }
        mean.x /= CGFloat(travels.count)
        mean.y /= CGFloat(travels.count)

        guard max(abs(mean.x), abs(mean.y)) >= configuration.minimumTravel else {
            if now - since > configuration.maximumDuration {
                // Too slow to be a swipe so far. Measure again from here.
                phase = .tracking(since: now, origins: positions)
            }
            return nil
        }

        let horizontal = abs(mean.x) >= abs(mean.y)
        let along = horizontal ? mean.x : mean.y
        let across = horizontal ? mean.y : mean.x
        guard abs(along) >= abs(across) * configuration.dominance else {
            phase = .spoiled
            return nil
        }
        let share = configuration.minimumTravel * configuration.fingerAgreement
        for travel in travels {
            let own = horizontal ? travel.x : travel.y
            guard (own > 0) == (along > 0), abs(own) >= share else {
                phase = .spoiled
                return nil
            }
        }

        phase = .fired
        if horizontal { return along > 0 ? .right : .left }
        // Trackpad y grows away from the user.
        return along > 0 ? .up : .down
    }
}
