import Combine
import SwiftUI
#if os(iOS)
import CoreHaptics
import UIKit
#endif

/// The touch exit is deliberately a sustained hold. Accessibility activation
/// and keyboard activation use an explicit confirmation rather than a timer.
struct NeoAppHoldToCloseButton: View {
    let hapticsEnabled: Bool
    var isEnabled = true
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var hold = NeoAppCloseHold()
    @GestureState private var isTouching = false
    @State private var cancelledUntilRelease = false
    @State private var showsConfirmation = false

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle().stroke(.primary.opacity(0.12), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: hold.progress)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if hold.isHolding {
                    Text("\(hold.remainingSeconds)")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                } else {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold))
                }
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 1) {
                Text("Hold to Close", tableName: "NeoApps")
                    .font(.subheadline.weight(.semibold))
                Text("Return to Neo Apps", tableName: "NeoApps")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .frame(minHeight: 52)
        .background(hold.isHolding ? Color.primary.opacity(0.06) : Color.clear, in: Capsule())
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isTouching) { _, touching, _ in touching = true }
                .onChanged { value in
                    guard isEnabled, scenePhase == .active, !cancelledUntilRelease else { return }
                    guard hypot(value.translation.width, value.translation.height) <= 20 else {
                        cancelledUntilRelease = true
                        hold.cancel()
                        return
                    }
                    hold.begin(hapticsEnabled: hapticsEnabled && !reduceMotion, completion: action)
                }
                .onEnded { _ in endTouch() }
        )
        // GestureState also resets after system cancellation, interruptions,
        // or a competing gesture recognizer; onEnded alone misses those cases.
        .onChange(of: isTouching) { _, touching in if !touching { endTouch() } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { endTouch() } }
        .onChange(of: hapticsEnabled) { _, _ in endTouch() }
        .onChange(of: isEnabled) { _, enabled in if !enabled { endTouch() } }
        .onDisappear { hold.cancel() }
        .focusable()
        .onKeyPress(keys: [.space, .return], phases: .down) { _ in
            requestAccessibleClose()
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NeoAppStrings.text("Close App"))
        .accessibilityHint(NeoAppStrings.text("Opens a confirmation to return to Neo Apps."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { requestAccessibleClose() }
        .neoConfirmationDialog(NeoAppStrings.text("Close App?"), isPresented: $showsConfirmation, titleVisibility: .visible) {
            Button(NeoAppStrings.text("Return to Neo Apps"), action: action)
            Button(NeoAppStrings.text("Cancel"), role: .cancel) {}
        }
    }

    private func requestAccessibleClose() {
        hold.cancel()
        showsConfirmation = true
    }

    private func endTouch() {
        hold.cancel()
        cancelledUntilRelease = false
    }
}

@MainActor
private final class NeoAppCloseHold: ObservableObject {
    static let duration: TimeInterval = 2.2
    @Published private(set) var progress = 0.0
    @Published private(set) var isHolding = false
    var remainingSeconds: Int { max(1, Int(ceil(Self.duration * (1 - progress)))) }
    private var task: Task<Void, Never>?
    private var finished = false
    #if os(iOS)
    private var engine: CHHapticEngine?
    private var player: CHHapticPatternPlayer?
    #endif

    func begin(hapticsEnabled: Bool, completion: @escaping () -> Void) {
        guard task == nil, !finished else { return }
        progress = 0
        isHolding = true
        startHaptics(enabled: hapticsEnabled)
        let start = ProcessInfo.processInfo.systemUptime
        task = Task { [weak self] in
            while let self {
                do { try await Task.sleep(for: .milliseconds(16)) }
                catch { return }
                guard !Task.isCancelled else { return }
                progress = min(1, (ProcessInfo.processInfo.systemUptime - start) / Self.duration)
                if progress >= 1 {
                    finished = true
                    isHolding = false
                    task = nil
                    stopHaptics()
                    #if os(iOS)
                    if hapticsEnabled, CHHapticEngine.capabilitiesForHardware().supportsHaptics {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                    #endif
                    completion()
                    return
                }
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isHolding = false
        progress = 0
        finished = false
        stopHaptics()
    }

    private func startHaptics(enabled: Bool) {
        #if os(iOS)
        guard enabled, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try CHHapticEngine()
            engine.isAutoShutdownEnabled = true
            try engine.start()
            var events: [CHHapticEvent] = []
            var time = 0.0
            while time < Self.duration {
                let fraction = time / Self.duration
                events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(0.16 + 0.74 * fraction)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(0.15 + 0.65 * fraction))
                ], relativeTime: time))
                time += 0.24 - 0.19 * fraction
            }
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            self.engine = engine
            self.player = player
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // Haptics are optional; the visible ring/countdown remains usable.
            stopHaptics()
        }
        #endif
    }

    private func stopHaptics() {
        #if os(iOS)
        try? player?.stop(atTime: CHHapticTimeImmediate)
        player = nil
        engine?.stop(completionHandler: nil)
        engine = nil
        #endif
    }
}
