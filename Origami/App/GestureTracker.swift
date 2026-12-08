// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// Turns raw frames plus the armed state into a gesture with a beginning and
/// an end. Wraps `GestureEngine` and adds the rules that need memory across
/// frames:
///
///  * A gesture begins with the first real movement, not at touch-down, so a
///    finger resting on the trackpad never raises or touches a window.
///  * Once two fingers have been down, lifting to one finger does not turn
///    into a move. The fingers must all lift first.
///  * With more than one trackpad attached, the one that started the gesture
///    owns it until its fingers lift.
///
/// Pure value type; no clocks other than the timestamps on the frames.
struct GestureTracker {
    enum Event: Equatable {
        case began(GestureKind)
        case changed(GestureUpdate)
        case ended
    }

    /// A device that owns the gesture but has been silent this long (it was
    /// unplugged or went to sleep mid-touch) gives up ownership.
    static let ownerTimeout: TimeInterval = 0.5

    var configuration: GestureEngine.Configuration {
        get { engine.configuration }
        set { engine.configuration = newValue }
    }

    /// A gesture is in progress.
    private(set) var isActive = false
    /// Kind of the latest update of the gesture in progress.
    private(set) var kind: GestureKind?

    private var engine: GestureEngine
    private var resizeLatched = false
    /// The trackpad whose fingers are down, if any.
    private(set) var ownerDevice: Int?
    private var ownerLastSeen: TimeInterval = 0

    init(configuration: GestureEngine.Configuration = GestureEngine.Configuration()) {
        engine = GestureEngine(configuration: configuration)
    }

    /// Ends whatever is in progress and forgets the fingers.
    mutating func cancel() -> [Event] {
        engine.reset()
        resizeLatched = false
        ownerDevice = nil
        return finish()
    }

    mutating func process(_ frame: TouchFrame, armed: Bool) -> [Event] {
        guard armed else { return cancel() }

        var events: [Event] = []
        if let owner = ownerDevice, owner != frame.deviceID {
            if abs(frame.timestamp - ownerLastSeen) < GestureTracker.ownerTimeout {
                return []
            }
            events += cancel()
        }

        let minimumSize = engine.configuration.minimumTouchSize
        let fingers = frame.touches.reduce(0) { $1.size >= minimumSize ? $0 + 1 : $0 }

        guard fingers > 0 else {
            // Every finger is up: the gesture is over and the next touch
            // starts from scratch.
            _ = engine.process(frame)
            resizeLatched = false
            ownerDevice = nil
            events += finish()
            return events
        }

        ownerDevice = frame.deviceID
        ownerLastSeen = frame.timestamp
        if fingers >= 2 { resizeLatched = true }

        guard let update = engine.process(frame) else { return events }
        if update.kind == .move, resizeLatched { return events }

        if !isActive {
            isActive = true
            events.append(.began(update.kind))
        }
        kind = update.kind
        events.append(.changed(update))
        return events
    }

    private mutating func finish() -> [Event] {
        guard isActive else { return [] }
        isActive = false
        kind = nil
        return [.ended]
    }
}
