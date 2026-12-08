// SPDX-License-Identifier: GPL-3.0-or-later
//
// The "practice sheet": a stand-in window the user can move and resize with
// the real gesture before Origami has any permission. Used by onboarding
// step 1 and by the test pad in Settings.

import AppKit
import Combine
import SwiftUI

final class PracticeModel: ObservableObject {
    @Published private(set) var offset: CGSize = .zero
    @Published private(set) var size: CGSize
    @Published private(set) var didMove = false
    @Published private(set) var didResize = false
    /// Modifier keys currently held, for lighting the key caps.
    @Published private(set) var heldModifiers: ModifierCombo = []

    /// Size of the area the sheet may travel in. Set by the view.
    var stageSize = CGSize(width: 456, height: 180)

    private let state: AppState
    private let defaultSize: CGSize
    private let announces: Bool

    private var cancellables = Set<AnyCancellable>()
    private var flagsMonitor: Any?
    private var settleWork: DispatchWorkItem?
    private var isRunning = false
    private var ownsPracticing = false
    private var isDisplaced = false
    private var travel: CGFloat = 0
    private var sizeChange: CGFloat = 0
    private var dragBase: CGSize?

    init(state: AppState, defaultSize: CGSize = CGSize(width: 200, height: 130), announces: Bool = true) {
        self.state = state
        self.defaultSize = defaultSize
        self.announces = announces
        self.size = defaultSize
    }

    deinit {
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
        }
    }

    // MARK: Lifecycle

    /// Starts listening for practice gestures and modifier keys.
    func start() {
        guard !isRunning else { return }
        isRunning = true

        state.practiceUpdates
            .sink { [weak self] update in self?.apply(update) }
            .store(in: &cancellables)

        state.$isArmed
            .sink { [weak self] armed in
                if !armed { self?.gestureEnded() }
            }
            .store(in: &cancellables)

        heldModifiers = ModifierCombo(eventFlags: NSEvent.modifierFlags)
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.heldModifiers = ModifierCombo(eventFlags: event.modifierFlags)
            return event
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        cancellables.removeAll()
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
        }
        flagsMonitor = nil
        settleWork?.cancel()
        settleWork = nil
        dragBase = nil
        isDisplaced = false
        heldModifiers = []
        offset = .zero
        size = defaultSize
    }

    /// Routes real gestures to the practice sheet (or back to real windows).
    /// Only clears the flag if this model was the one that set it.
    func setPracticing(_ practicing: Bool) {
        if practicing {
            ownsPracticing = true
            if !state.isPracticing { state.isPracticing = true }
        } else if ownsPracticing {
            ownsPracticing = false
            if state.isPracticing { state.isPracticing = false }
        }
    }

    func resetChecklist() {
        travel = 0
        sizeChange = 0
        didMove = false
        didResize = false
    }

    // MARK: Trackpad

    private func apply(_ update: GestureUpdate) {
        guard dragBase == nil else { return }
        let delta = update.delta
        var newSize = size
        var newOffset = offset

        switch update.kind {
        case .move:
            newOffset.width += delta.dx
            newOffset.height += delta.dy
            travel += abs(delta.dx) + abs(delta.dy)
        case .resize:
            newSize = clampedSize(CGSize(width: size.width + delta.dw, height: size.height + delta.dh))
            let appliedW = newSize.width - size.width
            let appliedH = newSize.height - size.height
            // The sheet is drawn from its centre, the delta is for a top-left origin.
            newOffset.width += delta.dx + appliedW / 2
            newOffset.height += delta.dy + appliedH / 2
            sizeChange += abs(appliedW) + abs(appliedH)
        }
        newOffset = clampedOffset(newOffset, for: newSize)

        isDisplaced = true
        // Direct manipulation is kept under Reduce Motion, just without the spring.
        if OrigamiMotion.systemReduceMotion {
            offset = newOffset
            size = newSize
        } else {
            withAnimation(OrigamiMotion.follow) {
                offset = newOffset
                size = newSize
            }
        }
        updateChecklist()
        scheduleSettle()
    }

    private func gestureEnded() {
        guard isDisplaced, dragBase == nil else { return }
        settle()
    }

    // MARK: Mouse (works without a trackpad)

    func dragChanged(_ translation: CGSize) {
        if dragBase == nil {
            dragBase = offset
            settleWork?.cancel()
        }
        guard let base = dragBase else { return }
        isDisplaced = true
        offset = clampedOffset(CGSize(width: base.width + translation.width,
                                      height: base.height + translation.height),
                               for: size)
        travel = max(travel, abs(translation.width) + abs(translation.height))
        updateChecklist()
    }

    func dragEnded() {
        dragBase = nil
        settle()
    }

    // MARK: Helpers

    private func updateChecklist() {
        if !didMove, travel > 30 {
            withAnimation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: OrigamiMotion.systemReduceMotion)) {
                didMove = true
            }
            if announces { Announcer.say(String(localized: "Moved")) }
        }
        if !didResize, sizeChange > 30 {
            withAnimation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: OrigamiMotion.systemReduceMotion)) {
                didResize = true
            }
            if announces { Announcer.say(String(localized: "Resized")) }
        }
    }

    /// There is no explicit "gesture ended" event for practice updates, so
    /// the sheet goes home after a short pause.
    private func scheduleSettle() {
        settleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settle() }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    private func settle() {
        settleWork?.cancel()
        settleWork = nil
        isDisplaced = false
        let animation = OrigamiMotion.pick(OrigamiMotion.settle, reduceMotion: OrigamiMotion.systemReduceMotion)
        withAnimation(animation) {
            offset = .zero
            size = defaultSize
        }
    }

    private func clampedSize(_ proposed: CGSize) -> CGSize {
        let minW = min(60, defaultSize.width)
        let minH = min(40, defaultSize.height)
        let maxW = max(minW, stageSize.width - 16)
        let maxH = max(minH, stageSize.height - 16)
        return CGSize(width: min(max(proposed.width, minW), maxW),
                      height: min(max(proposed.height, minH), maxH))
    }

    private func clampedOffset(_ proposed: CGSize, for size: CGSize) -> CGSize {
        let limitX = max(0, (stageSize.width - size.width) / 2 - 4)
        let limitY = max(0, (stageSize.height - size.height) / 2 - 4)
        return CGSize(width: min(max(proposed.width, -limitX), limitX),
                      height: min(max(proposed.height, -limitY), limitY))
    }
}

// MARK: - Views

/// The diagonal fold across the sheet.
private struct CreaseShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width / 3, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 2 / 3, y: rect.maxY))
        return path
    }
}

/// The paper rectangle itself.
struct PracticeSheetShape: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        shape
            .fill(Color(nsColor: .textBackgroundColor))
            .overlay(CreaseShape().stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .clipShape(shape)
            .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 2)
    }
}

/// Finger contacts mapped onto the stage. Kept as its own view so the
/// high-frequency touch updates do not re-render anything else.
struct TouchDotsView: View {
    @ObservedObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let touches = state.isPracticing ? state.hudTouches : []
            ZStack {
                ForEach(Array(touches.enumerated()), id: \.offset) { _, point in
                    Circle()
                        .fill(Color.accentColor.opacity(0.35))
                        .frame(width: 14, height: 14)
                        .position(x: point.x * geo.size.width,
                                  y: (1 - point.y) * geo.size.height)
                        .transition(reduceMotion
                                    ? AnyTransition.opacity
                                    : AnyTransition.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: reduceMotion),
                       value: touches.count)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The area the practice sheet lives in: sheet, touches, drag handling.
struct PracticeStage: View {
    @ObservedObject var model: PracticeModel
    let state: AppState
    let modifiers: ModifierCombo

    var body: some View {
        GeometryReader { geo in
            ZStack {
                TouchDotsView(state: state)
                PracticeSheetShape()
                    .frame(width: model.size.width, height: model.size.height)
                    .offset(model.offset)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in model.dragChanged(value.translation) }
                            .onEnded { _ in model.dragEnded() }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Practice sheet"))
                    .accessibilityHint(Text("Hold \(modifiers.spokenName), then drag with one finger to move or two fingers to resize."))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { model.stageSize = geo.size }
            .onChange(of: geo.size) { newSize in model.stageSize = newSize }
        }
    }
}

/// Display-only key caps for the active combo; each fills while it is held.
struct HeldKeyCaps: View {
    @ObservedObject var model: PracticeModel
    let modifiers: ModifierCombo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(modifiers.keys, id: \.rawValue) { key in
                KeyCap(glyph: key.symbols, isOn: model.heldModifiers.contains(key))
            }
        }
        // Key caps keep Apple's order, fn ⌃ ⌥ ⇧ ⌘, in right-to-left languages.
        .environment(\.layoutDirection, .leftToRight)
        .animation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: reduceMotion),
                   value: model.heldModifiers)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Keys to hold: \(modifiers.spokenName)"))
    }
}

/// The key caps as a button: clicking them offers the other combinations
/// right where the keys are shown, so the first thing a new user sees about
/// the keys is that they can be changed. Bound to the stored setting, so the
/// practice sheet and the text around it follow at once.
struct KeyComboPicker: View {
    @ObservedObject var model: PracticeModel
    @ObservedObject var settings: AppSettings

    @State private var isChoosing = false
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: { isChoosing = true }) {
            HStack(spacing: 6) {
                HeldKeyCaps(model: model, modifiers: settings.modifiers)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(shape.fill(Color.primary.opacity(isHovering || isChoosing ? 0.08 : 0)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(Text("Change the keys"))
        .accessibilityLabel(Text("Keys to hold: \(settings.modifiers.spokenName)"))
        .accessibilityHint(Text("Change the keys"))
        .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
            KeyComboList(settings: settings)
                .origamiPopoverBackground()
        }
    }
}

/// The list inside the popover: one radio button per combination. A system
/// radio group, so the arrow keys, Space and VoiceOver work as everywhere
/// else, and Esc closes the popover.
private struct KeyComboList: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Keys to hold")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Picker(selection: $settings.modifiers) {
                ForEach(ModifierCombo.choices(including: settings.modifiers), id: \.rawValue) { combo in
                    // The glyphs are isolated so they keep their order in
                    // right-to-left languages.
                    Text(verbatim: "\u{2066}\(combo.symbols)\u{2069}   \(combo.spokenName)")
                        .tag(combo)
                }
            } label: {
                Text("Keys to hold")
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        }
        .padding(14)
    }
}
