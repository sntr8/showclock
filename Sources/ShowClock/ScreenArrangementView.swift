import SwiftUI
import AppKit

// Mini diagram of the connected displays, arranged to match their real
// on-screen positions. Tap a display to select it; the selected one shows a
// live miniature of the actual clock as it will render there.
struct ScreenArrangementView: View {
    @Binding var selectedDisplayID: CGDirectDisplayID
    let theme: Theme
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var display: DisplayWindowController

    // A plain value snapshot of everything this diagram draws.
    //
    // Holding [NSScreen] here instead looked correct and silently never
    // updated: NSScreen is a class, and rearranging or hot-plugging displays
    // mutates the *existing* instances rather than producing new ones. So
    // re-reading NSScreen.screens handed back an array of the same object
    // identities, which compares equal to what @State already held — SwiftUI
    // saw no change and skipped the redraw, even though the frames inside had
    // moved. Copying the values out means a moved display genuinely differs.
    private struct ScreenInfo: Identifiable, Equatable {
        let id: CGDirectDisplayID
        let frame: CGRect
        let name: String
        // Passed to the preview so it insets for the notch exactly as the
        // real display window does.
        var topInset: CGFloat = 0
    }

    @State private var screens: [ScreenInfo] = ScreenArrangementView.currentScreens()

    private static func currentScreens() -> [ScreenInfo] {
        NSScreen.screens.map {
            ScreenInfo(id: $0.displayID, frame: $0.frame, name: $0.localizedName, topInset: $0.safeAreaInsets.top)
        }
    }

    // The display the clock is waiting to reopen on, drawn greyed out where
    // it last sat. If that spot is now taken (macOS rearranges the remaining
    // displays when the main one goes) or was never recorded, it goes to the
    // right of everything else instead, which is good enough to read as
    // "this one, unplugged".
    private var waitingScreen: ScreenInfo? {
        guard let id = display.waitingDisplayID, id == selectedDisplayID,
              !screens.contains(where: { $0.id == id }) else { return nil }
        var frame = settings.selectedDisplayFrame
        if frame.isEmpty || screens.contains(where: { $0.frame.intersects(frame) }) {
            let size = frame.isEmpty ? CGSize(width: 1920, height: 1080) : frame.size
            let union = screens.dropFirst().reduce(screens.first?.frame ?? .zero) { $0.union($1.frame) }
            frame = CGRect(x: union.maxX, y: union.maxY - size.height, width: size.width, height: size.height)
        }
        let name = settings.selectedDisplayName.isEmpty ? "Display" : settings.selectedDisplayName
        return ScreenInfo(id: id, frame: frame, name: name)
    }

    private var drawnScreens: [ScreenInfo] {
        screens + (waitingScreen.map { [$0] } ?? [])
    }

    private var unionFrame: CGRect {
        let all = drawnScreens
        return all.dropFirst().reduce(all.first?.frame ?? .zero) { $0.union($1.frame) }
    }

    private func refreshScreens() {
        screens = Self.currentScreens()
        // The selection is left alone when its display disappears. Re-pointing
        // it at the main screen (as this once did) saved the laptop as the
        // chosen display, which moved an open clock onto the laptop the moment
        // the show display dropped out. Kept as is, nothing shows as selected
        // while it's unplugged, and it's selected again once it's back.
        //
        // NSScreen.screens can still report the previous layout at the moment
        // the notification lands — the window server hasn't necessarily
        // settled yet. A deferred second read picks up the final arrangement,
        // otherwise a hot-plug leaves the diagram one change behind.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            screens = Self.currentScreens()
            rememberSelectedDisplay()
        }
    }

    // Only from the settled read, never the first one: the moment after a
    // hot-plug, the frame can still be the pre-change one.
    private func rememberSelectedDisplay() {
        guard let selected = screens.first(where: { $0.id == selectedDisplayID }) else { return }
        if settings.selectedDisplayFrame != selected.frame { settings.selectedDisplayFrame = selected.frame }
        if settings.selectedDisplayName != selected.name { settings.selectedDisplayName = selected.name }
    }

    var body: some View {
        GeometryReader { geo in
            let union = unionFrame
            // Room under the lowest displays for their name captions.
            let captionSpace: CGFloat = 14
            let scale = (union.width > 0 && union.height > 0)
                ? min(geo.size.width / union.width, (geo.size.height - captionSpace) / union.height) * 0.92
                : 1
            let offsetX = (geo.size.width - union.width * scale) / 2
            let offsetY = (geo.size.height - captionSpace - union.height * scale) / 2

            ZStack {
                ForEach(screens) { screen in
                    let isSelected = screen.id == selectedDisplayID
                    let width = max(screen.frame.width * scale, 1)
                    let height = max(screen.frame.height * scale, 1)
                    let midX = (screen.frame.minX - union.minX) * scale + offsetX + width / 2
                    // Flip Y: AppKit screen coordinates are bottom-left origin.
                    let midY = (union.maxY - screen.frame.maxY) * scale + offsetY + height / 2

                    // A Button, not a plain view + .onTapGesture: this sits
                    // inside a Form/List row, which has its own row-selection
                    // hit-testing that can swallow a bare tap gesture on a
                    // subview inconsistently. Buttons are the mechanism
                    // SwiftUI Lists/Forms specifically handle correctly
                    // alongside that, which a raw gesture recognizer isn't.
                    Button {
                        selectedDisplayID = screen.id
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(theme.backgroundColor)

                            if isSelected {
                                DisplayMirror(displaySize: screen.frame.size, topInset: screen.topInset)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }

                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(
                                    isSelected ? Color.accentColor : Color.secondary.opacity(0.4),
                                    lineWidth: isSelected ? 2 : 1
                                )
                        }
                        .frame(width: width, height: height)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: midX, y: midY)
                }

                if let waiting = waitingScreen {
                    let width = max(waiting.frame.width * scale, 1)
                    let height = max(waiting.frame.height * scale, 1)
                    let midX = (waiting.frame.minX - union.minX) * scale + offsetX + width / 2
                    let midY = (union.maxY - waiting.frame.maxY) * scale + offsetY + height / 2

                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(theme.backgroundColor.opacity(0.3))
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                        Text("Disconnected")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)

                        Button {
                            display.close()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Stop waiting for this display")
                        .padding(4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

                    }
                    .frame(width: width, height: height)
                    .position(x: midX, y: midY)
                }

                // Names go under each display, outside it: every corner
                // inside collides with something in some phase of the preview
                // (the current time along the top during the countdown,
                // "Show at"/"Next" along the bottom), and inside meant drawing
                // in the theme's colours, which vanished on some themes.
                // Drawn last so a display stacked directly below another
                // doesn't cover its neighbour's caption.
                ForEach(drawnScreens) { screen in
                    let width = max(screen.frame.width * scale, 1)
                    let midX = (screen.frame.minX - union.minX) * scale + offsetX + width / 2
                    let bottom = (union.maxY - screen.frame.minY) * scale + offsetY
                    let isSelected = screen.id == selectedDisplayID && screen.id != waitingScreen?.id

                    Text(screen.name)
                        .font(.system(size: 9, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: width)
                        .position(x: midX, y: bottom + 7)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        // The notification alone wasn't enough: `screens` is @State, so it's
        // seeded once and then only ever changed by a handler that is
        // subscribed *while this view is on screen*. Plug or unplug a display
        // with Settings closed and nothing observes it, so reopening Settings
        // still showed the old arrangement and only relaunching fixed it.
        // Re-reading on appear covers exactly that gap.
        .onAppear { refreshScreens() }
        .onChange(of: selectedDisplayID) { _, _ in rememberSelectedDisplay() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshScreens()
        }
        // Belt and braces for the common case of plugging a display in while
        // another app is focused: returning to ShowClock re-reads the layout
        // even if the notification was missed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshScreens()
        }
    }
}
