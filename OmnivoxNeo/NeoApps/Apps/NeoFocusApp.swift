import SwiftUI

/// A second compiled app demonstrates a module with no document or sensor access.
struct NeoFocusApp: View {
    @ObservedObject var context: NeoAppContext
    @ScaledMetric(relativeTo: .largeTitle) private var timerFontSize = 76
    @State private var duration = 25
    @State private var pausedSeconds = 25 * 60
    @State private var deadline: Date?
    @State private var error: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let seconds = remaining(at: timeline.date)
            ScrollView {
                VStack(spacing: 28) {
                    Image(systemName: seconds == 0 ? "checkmark.circle" : "timer")
                        .font(.system(size: 50, weight: .light))
                        .foregroundStyle(Neo.accent)
                        .accessibilityHidden(true)

                    Text(seconds == 0 ? NeoAppStrings.text("Session Complete") : NeoAppStrings.text("Time to Focus"))
                        .font(.title2.weight(.semibold))

                    Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: timerFontSize, weight: .light, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.45)
                        .lineLimit(1)
                        .accessibilityLabel(Text("Time Remaining", tableName: "NeoApps"))
                        .accessibilityValue(Text(Duration.seconds(seconds), format: .time(pattern: .minuteSecond)))

                    NeoPicker(NeoAppStrings.text("Session Length"), selection: Binding(
                        get: { duration },
                        set: { value in
                            duration = value
                            pausedSeconds = value * 60
                            save()
                        }
                    )) {
                        ForEach([15, 25, 45, 60], id: \.self) { minutes in
                            Text(String(format: NeoAppStrings.text("%d minutes"), minutes)).tag(minutes)
                        }
                    }
                    .neoPickerStyle(.menu)
                    .disabled(deadline != nil)

                    HStack(spacing: 16) {
                        Button(deadline == nil ? NeoAppStrings.text("Start") : NeoAppStrings.text("Pause")) {
                            if deadline == nil {
                                if pausedSeconds == 0 { pausedSeconds = duration * 60 }
                                deadline = Date().addingTimeInterval(TimeInterval(pausedSeconds))
                            } else {
                                pausedSeconds = remaining(at: .now)
                                deadline = nil
                            }
                            save()
                        }
                        .buttonStyle(NeoControlStyle(emphasis: .primary))

                        Button(NeoAppStrings.text("Reset")) {
                            deadline = nil
                            pausedSeconds = duration * 60
                            save()
                        }
                        .buttonStyle(NeoControlStyle(emphasis: .secondary))
                    }
                    .controlSize(.large)

                    Text("Your timer keeps time while you use another app. Return here to see when it finishes.", tableName: "NeoApps")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(28)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: seconds) { _, value in
                if value == 0, deadline != nil {
                    deadline = nil
                    pausedSeconds = 0
                    save()
                }
            }
        }
        .background(NeoBackground())
        .neoNavigationTitle(context.manifest.name)
        .onAppear(perform: restore)
        .neoAlert(NeoAppStrings.text("Could Not Save Timer"), isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button(NeoAppStrings.text("OK"), role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func remaining(at date: Date) -> Int {
        guard let deadline else { return pausedSeconds }
        return max(0, Int(ceil(deadline.timeIntervalSince(date))))
    }

    private func save() {
        do {
            let state = TimerState(duration: duration, pausedSeconds: pausedSeconds, deadline: deadline)
            try context.storage.writeData(JSONEncoder().encode(state), named: "timer.json")
        } catch { self.error = error.localizedDescription }
    }

    private func restore() {
        do {
            guard let data = try context.storage.readData(named: "timer.json") else { return }
            let state = try JSONDecoder().decode(TimerState.self, from: data)
            duration = [15, 25, 45, 60].contains(state.duration) ? state.duration : 25
            pausedSeconds = min(max(0, state.pausedSeconds), duration * 60)
            deadline = state.deadline
            if let deadline, deadline <= .now {
                self.deadline = nil
                pausedSeconds = 0
            }
        } catch { self.error = error.localizedDescription }
    }

    private struct TimerState: Codable {
        let duration: Int
        let pausedSeconds: Int
        let deadline: Date?
    }
}
