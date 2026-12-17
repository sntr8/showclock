import SwiftUI

// The pop-out's readout: the clock display mirrored 1:1 (DisplayMirror),
// plus QLab's own "how much set is left" estimate underneath (also shown in
// Settings via ShowRemainingView), which the display itself doesn't carry.
// The point is having both at a glance while working in another app.
struct MiniClockContent: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var qlab: QLabManager
    @State private var now = Date()
    @State private var flashOn = true

    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let flashTimer = Timer.publish(every: 1.0 / 3.0, on: .main, in: .common).autoconnect()

    // The display the clock goes on, at its last known size if it's
    // unplugged right now; 1080p if it has never been seen.
    private var displaySize: CGSize {
        if let screen = settings.selectedScreen { return screen.frame.size }
        let remembered = settings.selectedDisplayFrame.size
        return remembered.width > 0 && remembered.height > 0 ? remembered : CGSize(width: 1920, height: 1080)
    }

    // Matches ShowRemainingView's formatting in MainView, so the number
    // reads the same here as it does in Settings.
    private static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private var remainingText: String? {
        guard let remaining = qlab.totalRemainingSeconds else { return nil }
        return "Set remaining: \(Self.formatDuration(remaining))"
    }

    // Mirrors ShowRemainingView's overtime check in MainView: the show's end
    // time is fixed, so a projected end (now + QLab's own remaining-time
    // estimate) past it means the show is running long.
    private var runsLong: Bool {
        guard let remaining = qlab.totalRemainingSeconds else { return false }
        let projectedEnd = now.addingTimeInterval(remaining)
        return settings.showEndEnabled && projectedEnd > settings.showEndDate
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                DisplayMirror(
                    displaySize: displaySize,
                    topInset: settings.selectedScreen?.safeAreaInsets.top ?? 0
                )

                if let remainingText {
                    Text(remainingText)
                        .font(.system(size: geo.size.height * 0.1, weight: .regular, design: .monospaced))
                        .foregroundStyle(settings.selectedTheme.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .opacity(runsLong && !flashOn ? 0 : 1)
                        .padding(.horizontal, geo.size.width * 0.04)
                        .padding(.vertical, geo.size.height * 0.04)
                }
            }
            .background(settings.selectedTheme.backgroundColor)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .onReceive(clock) { now = $0 }
        .onReceive(flashTimer) { _ in flashOn.toggle() }
    }
}

// Content of the popped-out window (see MiniWindowController): the shared
// readout above, plus a way to dismiss it.
struct MiniClockView: View {
    @EnvironmentObject var settings: AppSettings
    let onClose: () -> Void
    @State private var hoveringClose = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            MiniClockContent()

            // Mouse-only, matching ContentView's kiosk close button — this
            // panel is a non-activating window with no title bar, so
            // there's otherwise no way to dismiss it beyond the Settings
            // toggle that opened it.
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .foregroundStyle(settings.selectedTheme.accentColor)
            .padding(6)
            .opacity(hoveringClose ? 0.9 : 0.25)
            .onHover { hoveringClose = $0 }
        }
        .frame(minWidth: 160, minHeight: 80)
    }
}
