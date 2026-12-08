// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// A pretend trackpad that plays a scripted gesture. Used by the
/// `-OrigamiDemo YES` launch argument so Origami can be demonstrated, and
/// screenshots taken, on a Mac with no trackpad attached.
final class SyntheticTouchSource: TouchSource {
    /// One stretch of the script. `touches` is given progress 0…1.
    struct Step {
        var duration: TimeInterval
        var touches: (Double) -> [TouchPoint]
    }

    static let deviceID = -1

    private let lock = NSLock()
    private var frameHandler: ((TouchFrame) -> Void)?
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "app.origami.synthetic-touch")
    private let script: [Step]
    private let frameInterval: TimeInterval

    /// Called on a background queue: `true` just before the first frame (the
    /// pretend modifier keys go down), `false` after the last.
    var onArmedChange: ((Bool) -> Void)?

    init(script: [Step] = SyntheticTouchSource.demoScript, frameRate: Double = 90) {
        self.script = script
        frameInterval = 1 / max(frameRate, 1)
    }

    deinit {
        timer?.cancel()
    }

    var onFrame: ((TouchFrame) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return frameHandler
        }
        set {
            lock.lock()
            frameHandler = newValue
            lock.unlock()
        }
    }

    var isAvailable: Bool { true }

    /// Plays the script once from the beginning.
    func start() {
        queue.async { [weak self] in
            guard let self, self.timer == nil else { return }
            let began = ProcessInfo.processInfo.systemUptime
            self.onArmedChange?(true)
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: self.frameInterval, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in
                self?.tick(began: began)
            }
            self.timer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.finish()
        }
    }

    // MARK: - Private (on `queue`)

    private func tick(began: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        var elapsed = now - began
        for step in script {
            if elapsed < step.duration {
                let progress = step.duration > 0 ? elapsed / step.duration : 1
                emit(step.touches(progress), at: now)
                return
            }
            elapsed -= step.duration
        }
        finish()
    }

    private func finish() {
        guard let timer else { return }
        timer.cancel()
        self.timer = nil
        // All fingers up, then the pretend keys.
        emit([], at: ProcessInfo.processInfo.systemUptime)
        onArmedChange?(false)
    }

    private func emit(_ touches: [TouchPoint], at time: TimeInterval) {
        onFrame?(TouchFrame(deviceID: SyntheticTouchSource.deviceID, timestamp: time, touches: touches))
    }

    // MARK: - The demo

    /// About five and a half seconds: one finger draws a loop (the window
    /// follows and returns), a pause, then two fingers spread and pinch (the
    /// window grows from its centre and shrinks back).
    static var demoScript: [Step] {
        let centre = CGPoint(x: 0.5, y: 0.5)
        func ease(_ t: Double) -> CGFloat {
            CGFloat(0.5 - 0.5 * cos(Double.pi * min(max(t, 0), 1)))
        }
        func pair(spread: CGFloat) -> [TouchPoint] {
            [
                TouchPoint(id: 2, position: CGPoint(x: centre.x - spread, y: centre.y - spread * 0.6)),
                TouchPoint(id: 3, position: CGPoint(x: centre.x + spread, y: centre.y + spread * 0.6)),
            ]
        }
        let narrow: CGFloat = 0.08
        let wide: CGFloat = 0.17
        return [
            Step(duration: 2.0) { t in
                let angle = 2 * Double.pi * t
                return [TouchPoint(id: 1, position: CGPoint(x: centre.x + 0.13 * CGFloat(sin(angle)),
                                                            y: centre.y + 0.07 * CGFloat(sin(2 * angle))))]
            },
            Step(duration: 0.3) { _ in [] },
            Step(duration: 1.5) { t in pair(spread: narrow + (wide - narrow) * ease(t)) },
            Step(duration: 1.5) { t in pair(spread: wide - (wide - narrow) * ease(t)) },
            Step(duration: 0.2) { _ in pair(spread: narrow) },
        ]
    }
}
