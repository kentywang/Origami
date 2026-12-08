// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import IOKit

/// Facts about the private touch struct, exposed so a unit test can assert
/// the layout on both architectures.
enum MultitouchLayout {
    static let touchSize = MemoryLayout<MTTouch>.size
    static let touchStride = MemoryLayout<MTTouch>.stride
    /// Touch states that mean "a finger is on the glass": make-touch (3) and
    /// touching (4). Hovering, lifting and lingering contacts are ignored.
    static let touchingStates: ClosedRange<Int32> = 3...4
}

/// The private MultitouchSupport entry points, resolved at run time.
///
/// Nothing here is linked at build time. If the framework or a required
/// symbol is missing, `shared` is `nil` and Origami simply reports that no
/// trackpad is available instead of failing to launch.
private struct MultitouchFunctions {
    typealias FrameCallback = @convention(c) (
        UnsafeMutableRawPointer?, UnsafeMutablePointer<MTTouch>?, Int32, Double, Int32
    ) -> Void
    typealias CreateList = @convention(c) () -> Unmanaged<CFMutableArray>?
    typealias Register = @convention(c) (UnsafeMutableRawPointer, FrameCallback) -> Void
    typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Int32
    typealias IsRunning = @convention(c) (UnsafeMutableRawPointer) -> Bool
    typealias GetDimensions = @convention(c) (
        UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>
    ) -> Int32

    let createList: CreateList
    let register: Register
    let unregister: Register
    let start: Start
    let stop: Stop
    let isRunning: IsRunning?
    let getDimensions: GetDimensions?

    static let shared: MultitouchFunctions? = load()

    private static func load() -> MultitouchFunctions? {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        guard
            let createList = symbol("MTDeviceCreateList", as: CreateList.self),
            let register = symbol("MTRegisterContactFrameCallback", as: Register.self),
            let unregister = symbol("MTUnregisterContactFrameCallback", as: Register.self),
            let start = symbol("MTDeviceStart", as: Start.self),
            let stop = symbol("MTDeviceStop", as: Stop.self)
        else { return nil }
        return MultitouchFunctions(
            createList: createList,
            register: register,
            unregister: unregister,
            start: start,
            stop: stop,
            isRunning: symbol("MTDeviceIsRunning", as: IsRunning.self),
            getDimensions: symbol("MTDeviceGetSensorSurfaceDimensions", as: GetDimensions.self)
        )
    }
}

/// Maps a device pointer back to the object that is listening to it. The
/// framework's callback is a plain C function and cannot capture anything,
/// so this table is how a frame finds its way home.
private enum MultitouchRegistry {
    struct Entry {
        weak var source: MultitouchSource?
        let deviceID: Int
        let surfaceSize: CGSize
    }

    private static let lock = NSLock()
    private static var entries: [UnsafeMutableRawPointer: Entry] = [:]

    static func add(_ device: UnsafeMutableRawPointer, entry: Entry) {
        lock.lock()
        entries[device] = entry
        lock.unlock()
    }

    static func remove(_ device: UnsafeMutableRawPointer) {
        lock.lock()
        entries[device] = nil
        lock.unlock()
    }

    static func entry(for device: UnsafeMutableRawPointer) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[device]
    }
}

/// Called by MultitouchSupport on its own thread for every frame.
private let multitouchFrameCallback: MultitouchFunctions.FrameCallback = { device, touches, count, _, _ in
    guard let device, let entry = MultitouchRegistry.entry(for: device), let source = entry.source else {
        return
    }
    var points: [TouchPoint] = []
    // The buffer holds exactly `count` touches and may be null when there
    // are none. Never read past it.
    if let touches, count > 0 {
        let buffer = UnsafeBufferPointer(start: touches, count: Int(count))
        points.reserveCapacity(buffer.count)
        for touch in buffer where MultitouchLayout.touchingStates.contains(touch.state) {
            let x = CGFloat(touch.normalized.position.x)
            let y = CGFloat(touch.normalized.position.y)
            guard x.isFinite, y.isFinite else { continue }
            points.append(TouchPoint(id: Int(touch.identifier),
                                     position: CGPoint(x: x, y: y),
                                     size: CGFloat(touch.total)))
        }
    }
    // Stamped with the host clock rather than the device's, so frames from
    // two trackpads can be compared.
    source.deliver(TouchFrame(deviceID: entry.deviceID,
                              timestamp: ProcessInfo.processInfo.systemUptime,
                              touches: points,
                              surfaceSize: entry.surfaceSize))
}

/// Raw touches from every trackpad attached to the Mac: built-in, Magic
/// Trackpad, or both.
///
/// Devices come and go (Bluetooth, sleep, fast user switching), so the list
/// is rebuilt whenever IOKit reports a multitouch device appearing or
/// disappearing, after wake, and when the login session becomes active
/// again. `start()` and `stop()` must be called on the main thread; frames
/// are delivered on a thread owned by the framework.
final class MultitouchSource: TouchSource {
    private let lock = NSLock()
    private var frameHandler: ((TouchFrame) -> Void)?
    private var available = false

    // Everything below is main thread only.
    private var wantsRunning = false
    private var sessionIsActive = true
    private var isAsleep = false
    private var deviceList: CFMutableArray?
    private var devices: [UnsafeMutableRawPointer] = []
    private var nextDeviceID = 1
    private var pendingRebuild: DispatchWorkItem?
    private var notificationPort: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    /// Called on the main thread when the first trackpad appears or the last
    /// one goes away.
    var onAvailabilityChange: ((Bool) -> Void)?

    init() {}

    deinit {
        // Normally `stop()` has run. This is the safety net.
        teardownDevices()
        removeObservers()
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

    var isAvailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return available
    }

    func start() {
        guard !wantsRunning else { return }
        wantsRunning = true
        installObservers()
        rebuildDevices()
    }

    func stop() {
        guard wantsRunning else { return }
        wantsRunning = false
        pendingRebuild?.cancel()
        pendingRebuild = nil
        removeObservers()
        teardownDevices()
        setAvailable(false)
    }

    fileprivate func deliver(_ frame: TouchFrame) {
        onFrame?(frame)
    }

    // MARK: - Devices

    private func rebuildDevices() {
        teardownDevices()
        guard wantsRunning, sessionIsActive, !isAsleep, let functions = MultitouchFunctions.shared else {
            setAvailable(false)
            return
        }
        guard let list = functions.createList()?.takeRetainedValue() else {
            setAvailable(false)
            return
        }
        deviceList = list
        let count = CFArrayGetCount(list)
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            let entry = MultitouchRegistry.Entry(source: self,
                                                 deviceID: nextDeviceID,
                                                 surfaceSize: surfaceSize(of: device, using: functions))
            nextDeviceID += 1
            MultitouchRegistry.add(device, entry: entry)
            functions.register(device, multitouchFrameCallback)
            _ = functions.start(device, 0)
            devices.append(device)
        }
        setAvailable(!devices.isEmpty)
    }

    private func teardownDevices() {
        guard !devices.isEmpty || deviceList != nil else { return }
        if let functions = MultitouchFunctions.shared {
            for device in devices {
                functions.unregister(device, multitouchFrameCallback)
                if functions.isRunning?(device) ?? true {
                    _ = functions.stop(device)
                }
            }
        }
        devices.forEach { MultitouchRegistry.remove($0) }
        devices = []
        // A frame may still be in flight on the framework's thread. Keep the
        // device objects alive a little longer before letting them go.
        if let list = deviceList {
            deviceList = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                withExtendedLifetime(list) {}
            }
        }
    }

    private func surfaceSize(of device: UnsafeMutableRawPointer, using functions: MultitouchFunctions) -> CGSize {
        guard let getDimensions = functions.getDimensions else { return TouchFrame.defaultSurfaceSize }
        var width: Int32 = 0
        var height: Int32 = 0
        guard getDimensions(device, &width, &height) == 0 else { return TouchFrame.defaultSurfaceSize }
        // Reported in hundredths of a millimetre.
        let size = CGSize(width: CGFloat(width) / 100, height: CGFloat(height) / 100)
        let plausible: ClosedRange<CGFloat> = 20...500
        guard plausible.contains(size.width), plausible.contains(size.height) else {
            return TouchFrame.defaultSurfaceSize
        }
        return size
    }

    private func setAvailable(_ value: Bool) {
        lock.lock()
        let changed = available != value
        available = value
        lock.unlock()
        if changed { onAvailabilityChange?(value) }
    }

    private func scheduleRebuild(after delay: TimeInterval) {
        pendingRebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingRebuild = nil
            self.rebuildDevices()
        }
        pendingRebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Hot-plug, sleep, sessions

    private func installObservers() {
        installDeviceNotifications()

        let center = NSWorkspace.shared.notificationCenter
        func observe(_ name: Notification.Name, _ body: @escaping (MultitouchSource) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                body(self)
            }
            workspaceObservers.append(token)
        }
        observe(NSWorkspace.willSleepNotification) { source in
            source.isAsleep = true
            source.pendingRebuild?.cancel()
            source.pendingRebuild = nil
            source.teardownDevices()
        }
        observe(NSWorkspace.didWakeNotification) { source in
            source.isAsleep = false
            // Bluetooth trackpads take a moment to reconnect after wake.
            source.scheduleRebuild(after: 3)
        }
        observe(NSWorkspace.sessionDidResignActiveNotification) { source in
            // Two login sessions listening at once breaks frame delivery for
            // both, so let go while another user is at the Mac.
            source.sessionIsActive = false
            source.pendingRebuild?.cancel()
            source.pendingRebuild = nil
            source.teardownDevices()
        }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { source in
            source.sessionIsActive = true
            source.scheduleRebuild(after: 1)
        }
    }

    private func installDeviceNotifications() {
        guard notificationPort == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notificationPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        let callback: IOServiceMatchingCallback = { context, iterator in
            // The iterator must be emptied for the notification to fire again.
            MultitouchSource.drain(iterator)
            guard let context else { return }
            let source = Unmanaged<MultitouchSource>.fromOpaque(context).takeUnretainedValue()
            // Devices settle for a moment after appearing.
            source.scheduleRebuild(after: 2)
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            // Each registration consumes one reference to its dictionary.
            guard let matching = IOServiceMatching("AppleMultitouchDevice") else { continue }
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, kind, matching, callback, context, &iterator)
            guard result == KERN_SUCCESS else { continue }
            // Emptying the iterator once arms the notification.
            MultitouchSource.drain(iterator)
            iterators.append(iterator)
        }
    }

    private static func drain(_ iterator: io_iterator_t) {
        while true {
            let object = IOIteratorNext(iterator)
            if object == 0 { break }
            IOObjectRelease(object)
        }
    }

    private func removeObservers() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        workspaceObservers = []
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let port = notificationPort {
            IONotificationPortDestroy(port)
            notificationPort = nil
        }
    }
}
