// SPDX-License-Identifier: GPL-3.0-or-later
//
// Crash reports, kept on this Mac only. macOS writes a report whenever an
// app crashes; at launch Origami copies the ones written for it since the
// last launch into its own folder, so they can be counted, shown, attached
// to a bug report by the user, and deleted. Nothing here opens a
// connection: a report leaves the Mac only if the user drags it into an
// issue themselves.

import Combine
import Foundation
import MetricKit

/// A real folder of report files.
struct FolderCrashReportDirectory: CrashReportDirectory {
    let url: URL

    func files() -> [CrashReportFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: url,
                                                                      includingPropertiesForKeys: keys,
                                                                      options: [.skipsHiddenFiles]) else { return [] }
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate else { return nil }
            return CrashReportFile(url: url, modified: modified, size: values.fileSize ?? 0)
        }
    }

    func head(of file: CrashReportFile, bytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: bytes) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Origami's own folder of reports: copies of the reports macOS wrote, the
/// text of uncaught exceptions, and diagnostics delivered by MetricKit.
final class CrashReportStore {
    /// What Origami writes itself, as opposed to what it copies.
    enum Kind: String {
        case exception
        case metricKit = "metrickit"

        var fileExtension: String { self == .exception ? "txt" : "json" }
    }

    static let checkedKey = "crashReportsCheckedAt"
    /// Where macOS puts the reports of the user's apps.
    static let systemFolder = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)

    let folder: URL
    private let system: CrashReportDirectory
    private let processName: String
    private let bundleID: String
    private let defaults: UserDefaults
    private let now: () -> Date
    private let lock = NSLock()

    init(folder: URL,
         system: CrashReportDirectory,
         processName: String,
         bundleID: String,
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = { Date() }) {
        self.folder = folder
        self.system = system
        self.processName = processName
        self.bundleID = bundleID
        self.defaults = defaults
        self.now = now
    }

    /// The store the app uses.
    static func standard() -> CrashReportStore {
        CrashReportStore(folder: Diagnostics.folder.appendingPathComponent("Reports", isDirectory: true),
                         system: FolderCrashReportDirectory(url: systemFolder),
                         processName: ProcessInfo.processInfo.processName,
                         bundleID: Bundle.main.bundleIdentifier ?? "")
    }

    /// The kept reports, newest first.
    func reports() -> [CrashReportFile] {
        FolderCrashReportDirectory(url: folder).files().sorted(by: CrashReportFinder.newestFirst)
    }

    /// Whether a kept file tells of a crash (and not of a hang or of
    /// something MetricKit reported later about a crash already known).
    static func isCrash(_ name: String) -> Bool {
        !name.contains("-\(Kind.metricKit.rawValue)-")
    }

    /// Copies in the reports macOS wrote since the last look. The first
    /// look only notes the time: crashes from before are not dug up.
    /// Answers how many were copied.
    @discardableResult
    func importNewReports() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let started = now()
        let stored = defaults.object(forKey: CrashReportStore.checkedKey) as? Double
        defaults.set(started.timeIntervalSince1970, forKey: CrashReportStore.checkedKey)
        guard let stored else { return 0 }

        let known = Set(reports().map(\.name))
        let found = CrashReportFinder.newReports(in: system,
                                                 processName: processName,
                                                 bundleID: bundleID,
                                                 since: Date(timeIntervalSince1970: stored),
                                                 known: known)
        guard !found.isEmpty else { return 0 }
        var copied = 0
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Only the newest few can survive retention; do not copy the rest.
        for file in found.prefix(CrashReportRetention.maximumCount) {
            let target = folder.appendingPathComponent(file.name)
            if (try? FileManager.default.copyItem(at: file.url, to: target)) != nil { copied += 1 }
        }
        return copied
    }

    /// Writes a report of Origami's own. Called from the exception handler
    /// and from MetricKit's queue.
    @discardableResult
    func save(_ data: Data, kind: Kind) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let stem = "\(processName)-\(kind.rawValue)-\(formatter.string(from: now()))"
        var url = folder.appendingPathComponent("\(stem).\(kind.fileExtension)")
        // Two in the same second must not overwrite each other.
        var copy = 2
        while FileManager.default.fileExists(atPath: url.path), copy < 100 {
            url = folder.appendingPathComponent("\(stem)-\(copy).\(kind.fileExtension)")
            copy += 1
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Deletes what is older than thirty days or beyond the newest ten.
    func applyRetention() {
        lock.lock()
        defer { lock.unlock() }
        for file in CrashReportRetention.expired(reports(), now: now()) {
            try? FileManager.default.removeItem(at: file.url)
        }
    }

    /// Deletes every kept report. The copies macOS keeps are its own.
    func deleteAll() {
        lock.lock()
        defer { lock.unlock() }
        for file in reports() {
            try? FileManager.default.removeItem(at: file.url)
        }
    }
}

/// What the UI observes about crash reports: how many are kept, the one the
/// user has yet to dismiss, and a counter that goes up each time the banner
/// should come forward. Use on the main thread.
final class CrashReportCenter: ObservableObject {
    @Published private(set) var notice: CrashNotice
    /// Incremented when the banner should be shown (again).
    @Published private(set) var bannerRequests = 0
    @Published private(set) var reportCount = 0

    let store: CrashReportStore
    private let defaults: UserDefaults
    private let breadcrumbs: BreadcrumbStore?
    private let log: (DiagnosticEvent) -> Void
    private let queue = DispatchQueue(label: "com.kentywang.Origami.crash-reports", qos: .utility)
    private var reports: [CrashReportFile] = []
    /// The sample file of `-OrigamiPreviewCrashReport`. While it is set
    /// nothing about the notice is saved.
    private var previewFile: URL?

    private static let pendingKey = "crashNoticePending"
    private static let announcedKey = "crashNoticeAnnounced"

    init(store: CrashReportStore,
         defaults: UserDefaults = .standard,
         breadcrumbs: BreadcrumbStore? = nil,
         log: @escaping (DiagnosticEvent) -> Void = { Diagnostics.log($0) }) {
        self.store = store
        self.defaults = defaults
        self.breadcrumbs = breadcrumbs
        self.log = log
        notice = CrashNotice(pending: defaults.string(forKey: CrashReportCenter.pendingKey),
                             announced: defaults.stringArray(forKey: CrashReportCenter.announcedKey) ?? [])
    }

    /// Looks for new reports off the main thread and announces what it
    /// finds. Never blocks the caller.
    func check(completion: (() -> Void)? = nil) {
        queue.async { [weak self, store] in
            store.importNewReports()
            store.applyRetention()
            let reports = store.reports()
            DispatchQueue.main.async {
                self?.apply(reports)
                completion?()
            }
        }
    }

    /// Takes in the current list of kept reports.
    func apply(_ reports: [CrashReportFile]) {
        self.reports = reports
        if reportCount != reports.count { reportCount = reports.count }
        guard previewFile == nil else { return }
        let names = reports.map(\.name)
        handle(.existing(Set(names)))
        handle(.found(names.filter(CrashReportStore.isCrash)))
    }

    func handle(_ event: CrashNotice.Event) {
        let result = CrashNotice.reduce(notice, event)
        let fresh = result.state.announced.count - notice.announced.count
        if result.state != notice {
            notice = result.state
            if previewFile == nil {
                defaults.set(notice.pending, forKey: CrashReportCenter.pendingKey)
                defaults.set(notice.announced, forKey: CrashReportCenter.announcedKey)
            }
        }
        if result.showsBanner {
            log(.crashReportsFound(max(fresh, 1)))
            bannerRequests += 1
        }
    }

    /// The menu row was chosen: bring the banner back.
    func requestBanner() {
        guard notice.pending != nil else { return }
        bannerRequests += 1
    }

    /// The notice has been dealt with: the banner and the menu row go.
    func dismiss() {
        if previewFile != nil {
            previewFile = nil
            notice.pending = nil
            return
        }
        handle(.dismissed)
    }

    /// The report the notice is about.
    var pendingReport: URL? {
        if let previewFile { return previewFile }
        guard let pending = notice.pending else { return nil }
        return reports.first { $0.name == pending }?.url
    }

    var newestReport: URL? {
        reports.first?.url
    }

    /// Deletes every kept report and the breadcrumbs.
    func deleteAll() {
        store.deleteAll()
        breadcrumbs?.removeAll()
        apply(store.reports())
    }

    /// Shows the notice for a sample report, for `-OrigamiPreviewCrashReport`.
    func showPreview(sample: URL) {
        previewFile = sample
        notice.pending = sample.lastPathComponent
        bannerRequests += 1
    }
}

/// Writes down an Objective-C exception nobody caught, then lets the
/// process die the way it was going to, so the system still writes its own
/// report. An exception handler runs as ordinary code, so writing a file
/// here is safe. There are deliberately no signal handlers: little may be
/// done inside one, and macOS already records those crashes.
enum UncaughtExceptionRecorder {
    private static var store: CrashReportStore?
    private static var previous: (@convention(c) (NSException) -> Void)?

    static func install(store: CrashReportStore) {
        self.store = store
        previous = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler { exception in
            UncaughtExceptionRecorder.record(exception)
        }
    }

    /// Taken by the first exception to arrive. Another one raised while it is
    /// being written down (on this thread or another) goes straight on to
    /// the previous handler, so the handler can never call itself in a loop
    /// or write two files for one crash. Taken by the first exception and
    /// never given back: the process is on its way out.
    private static let recording = NSLock()
    /// The reason is text from whoever raised the exception. It is kept
    /// short, so a report cannot carry much more than the error itself.
    static let maximumReasonLength = 500
    static let maximumFrames = 128

    private static func record(_ exception: NSException) {
        guard recording.try() else {
            previous?(exception)
            return
        }
        let info = Bundle.main.infoDictionary
        let text = ExceptionReport.text(name: exception.name.rawValue,
                                        reason: exception.reason.map { String($0.prefix(maximumReasonLength)) },
                                        callStack: Array(exception.callStackSymbols.prefix(maximumFrames)),
                                        version: (info?["CFBundleShortVersionString"] as? String) ?? "",
                                        build: (info?["CFBundleVersion"] as? String) ?? "",
                                        system: SystemFacts.system,
                                        date: Date())
        store?.save(Data(text.utf8), kind: .exception)
        Diagnostics.log(.uncaughtException)
        Diagnostics.breadcrumbs.flush()
        previous?(exception)
    }
}

/// Receives the crash and hang diagnostics macOS gathers by itself and
/// hands over about a day later. They are stored as the JSON MetricKit
/// provides. MetricKit delivers them to the app on this Mac; it sends
/// nothing to Origami's developers.
final class MetricDiagnosticsSubscriber: NSObject, MXMetricManagerSubscriber {
    private let store: CrashReportStore
    private let onStored: () -> Void

    /// - Parameter onStored: called on the main thread after a payload
    ///   was saved.
    init(store: CrashReportStore, onStored: @escaping () -> Void) {
        self.store = store
        self.onStored = onStored
        super.init()
        MXMetricManager.shared.add(self)
    }

    deinit {
        MXMetricManager.shared.remove(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var stored = false
        for payload in payloads {
            let crashes = payload.crashDiagnostics?.count ?? 0
            let hangs = payload.hangDiagnostics?.count ?? 0
            guard crashes + hangs > 0 else { continue }
            if store.save(payload.jsonRepresentation(), kind: .metricKit) != nil {
                stored = true
                Diagnostics.log(.diagnosticPayloadStored(crashes: crashes, hangs: hangs))
            }
        }
        guard stored else { return }
        store.applyRetention()
        DispatchQueue.main.async { [onStored] in onStored() }
    }
}

/// Facts about the Mac, for the diagnostics summary.
enum SystemFacts {
    /// Such as "15.2 (24C101)".
    static var system: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var text = "\(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion != 0 { text += ".\(version.patchVersion)" }
        if let build = sysctl("kern.osversion") { text += " (\(build))" }
        return text
    }

    /// The model identifier, such as "Mac15,6".
    static var model: String {
        sysctl("hw.model") ?? "unknown"
    }

    /// The architecture this process runs as.
    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
