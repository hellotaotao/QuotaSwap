import SwiftUI

struct QuotaSwapApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            MenuLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuLabel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if model.blocked {
            Image(systemName: "exclamationmark.triangle")
        } else if let usage = model.currentRow?.usage {
            // Redrawn whenever the model changes, at least every 5 minutes, so the ticks keep up.
            let lines = MenuBarGauge.lines(usage)
            Image(nsImage: MenuBarGauge.image(lines))
                .accessibilityLabel(MenuBarGauge.accessibilityText(lines))
        } else {
            Image(systemName: "person.2.circle")
        }
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if model.blocked { blockedNotice }
            if let account = model.unsavedAccount { unsavedNotice(account) }
            if model.rows.isEmpty && model.unsavedAccount == nil {
                Text("No saved accounts yet. Sign in to Claude, then reopen this menu.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(model.rows) { row in
                AccountRow(row: row, model: model)
            }
            if let other = model.commandOtherAccount, let current = model.currentRow?.profile {
                CommandNotice(other: model.rows.first { $0.profile.uuid == other }?.profile.email ?? "an account that isn't saved here",
                              target: current.email ?? current.name,
                              hasSaved: model.command.saved.contains(current.uuid ?? ""),
                              disabled: model.busy != nil,
                              switchIt: { model.perform(.switchCommand(current.name)) },
                              signIn: { model.signInCommand() })
            }
            if model.switchesCommand, case .unsupported(let reason) = model.command.state {
                Notice(color: .orange) {
                    Text("QuotaSwap can't switch the claude command: \(reason). Switching Claude still works.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let busy = model.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.callout)
                }
            } else if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Toggle("Open at login", isOn: Binding(get: { model.loginItem == .on }, set: { model.setOpenAtLogin($0) }))
                .toggleStyle(.checkbox)
                .font(.callout)
            if model.command.state != .absent {
                Toggle("Switch the claude command too", isOn: Binding(get: { model.switchesCommand }, set: { model.setSwitchesCommand($0) }))
                    .toggleStyle(.checkbox)
                    .font(.callout)
                    .help("When you switch accounts, the claude command in Terminal signs in to the same account")
            }
            if let showGitHistory = model.showGitHistory {
                Toggle("Show Git history button in Claude", isOn: Binding(get: { showGitHistory }, set: { model.setShowGitHistory($0) }))
                    .toggleStyle(.checkbox)
                    .font(.callout)
                    .help("A button above Claude Code's prompt that opens the project's commit history beside the chat")
            }
            footer
            Divider()
            TypeAloudLink()
        }
        .padding(14)
        .frame(width: 340)
        .background(WindowShadowRefresher())
        .onAppear { model.menuOpened() }
        // The menu's window can outlive a close, so onAppear alone may miss later openings.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            model.menuOpened()
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("QuotaSwap").font(.headline)
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                Text("v\(version)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            RefreshStatus(model: model)
        }
    }

    private var blockedNotice: some View {
        Notice(color: .orange) {
            Text("\(model.claudeVersion.map { "Claude \($0)" } ?? "Claude") changed its internal layout, so switching is disabled until QuotaSwap is updated.")
                .font(.callout)
            ForEach(model.failedChecks, id: \.name) { check in
                Text("• \(check.name): \(check.detail)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func unsavedNotice(_ account: String) -> some View {
        UnsavedNotice(account: account, confirming: model.pending == .save,
                      disabled: model.blocked || model.busy != nil,
                      ask: { model.pending = .save }, confirm: { model.perform(.save) }, cancel: { model.pending = nil })
    }

    private var footer: some View {
        HStack {
            if model.pending == .add {
                ConfirmRow(text: "Claude restarts at the sign-in screen."
                           + (model.currentRow?.profile.email.map { " \($0) stays saved." } ?? ""),
                           confirm: "Continue") { model.perform(.add) } cancel: { model.pending = nil }
            } else {
                Button("Add account…") { model.pending = .add }
                    .disabled(model.blocked || model.busy != nil || model.unsavedAccount != nil)
                    .help(model.unsavedAccount != nil ? "Save the signed-in account first" : "Sign Claude out locally, then sign in to another account")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .buttonStyle(.borderless)
    }
}

/// A quiet credit line for another app, kept below QuotaSwap's own controls so it doesn't
/// read as one of them.
struct TypeAloudLink: View {
    @State private var hovering = false

    private static let icon = Bundle.main.image(forResource: "TypeAloudIcon")

    var body: some View {
        Link(destination: URL(string: "https://typealoud.app/?utm_source=quotaswap&utm_medium=app")!) {
            HStack(spacing: 5) {
                if let icon = Self.icon {
                    Image(nsImage: icon).resizable().frame(width: 13, height: 13)
                }
                Text("Also by the maker: TypeAloud, free voice typing ↗").underline(hovering)
            }
            .font(.caption)
            .foregroundStyle(hovering ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open typealoud.app")
        .frame(maxWidth: .infinity)
    }
}

/// Says how fresh the usage numbers are and refreshes them when clicked.
struct RefreshStatus: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button { model.refresh(force: true) } label: {
            HStack(spacing: 4) {
                if model.refreshing {
                    ProgressView().controlSize(.mini)
                    Text("Updating…")
                } else {
                    TimelineView(.periodic(from: .now, by: 20)) { context in
                        Text(updatedText(model.lastUpdated, now: context.date))
                    }
                    Image(systemName: "arrow.clockwise")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(model.busy != nil || model.refreshing)
        .help("Refresh usage now. It also refreshes when you open this menu and every 5 minutes.")
    }
}

func updatedText(_ date: Date?, now: Date = Date()) -> String {
    guard let date else { return "Refresh" }
    let minutes = Int(now.timeIntervalSince(date) / 60)
    if minutes < 1 { return "Updated just now" }
    if minutes < 60 { return "Updated \(minutes)m ago" }
    return "Updated \(minutes / 60)h ago"
}

struct AccountRow: View {
    let row: AppModel.Row
    @ObservedObject var model: AppModel

    private var isCurrent: Bool { row.profile.uuid == model.currentUUID }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                Text(row.profile.email ?? row.profile.name).fontWeight(.medium).lineLimit(1)
                Spacer()
                if row.loading { ProgressView().controlSize(.small) }
                if !isCurrent && model.pending != .switchTo(row.id) {
                    Button("Use account") { model.pending = .switchTo(row.id) }
                        .disabled(model.blocked || model.busy != nil || model.unsavedAccount != nil)
                        .help("Switch Claude to \(row.profile.email ?? row.profile.name)")
                }
            }
            if model.pending == .switchTo(row.id) {
                ConfirmRow(text: "Claude restarts signed in as \(row.profile.email ?? row.profile.name).", confirm: "Switch") {
                    model.perform(.switchTo(row.id))
                } cancel: { model.pending = nil }
            }
            // SwiftUI skips a view whose inputs are unchanged, and a window's reset time stays the
            // same until it resets. So the clock is an input too, or the time left would freeze.
            TimelineView(.periodic(from: .now, by: 20)) { context in
                let now = max(context.date, Date())
                VStack(alignment: .leading, spacing: 6) {
                    UsageBar(title: "5h", window: row.usage?.fiveHour, length: 5 * 3600, loaded: row.usage != nil, now: now)
                    UsageBar(title: "Week", window: row.usage?.sevenDay, length: 7 * 86400, loaded: row.usage != nil, now: now)
                }
            }
            if let error = row.error {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(isCurrent ? 0.08 : 0.035)))
    }
}

struct UsageBar: View {
    let title: String
    let window: UsageWindow?
    let length: TimeInterval
    let loaded: Bool
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
            if let value = window?.utilization {
                let elapsed = elapsedFraction(resetsAt: window?.resetsAt, length: length, now: now)
                PaceBar(used: min(max(value, 0), 100) / 100, elapsed: elapsed,
                        color: Pace(usedPercent: value, elapsed: elapsed).color)
                    .help(elapsed.map { "\(percent(value)) used, \(percent($0 * 100)) of the window elapsed" } ?? "\(percent(value)) used")
                Text(percent(value)).font(.caption).monospacedDigit().frame(width: 34, alignment: .trailing)
                ResetLabel(resetsAt: window?.resetsAt, now: now)
            } else {
                Text(loaded ? "not reported" : "—").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }
}

/// In dark mode the menu window's thin outline is part of its shadow, and AppKit keeps the old
/// shadow when the window grows or shrinks while open, so the outline stops short of the new
/// corners. This view tracks the content's size and has the shadow recomputed on every change.
struct WindowShadowRefresher: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { RefreshingView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class RefreshingView: NSView {
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            DispatchQueue.main.async { [weak self] in self?.window?.invalidateShadow() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.invalidateShadow()
        }
    }
}

/// Time until the window resets, behind a clock so it reads as a time, not a button.
struct ResetLabel: View {
    let resetsAt: Date?
    let now: Date

    var body: some View {
        HStack(spacing: 3) {
            if let left = shortDuration(until: resetsAt, now: now), let resetsAt {
                Image(systemName: "clock")
                Text(left).monospacedDigit()
                    .help("Resets in \(left) (\(resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())))")
            } else {
                // Claude reports no reset time until the first message opens a window.
                Text("not started")
                    .help("The window starts with your next message, so there is no reset time yet")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(width: 66, alignment: .trailing)
    }
}

/// Usage bar with a tick marking how much of the window has elapsed.
struct PaceBar: View {
    let used: Double  // 0...1
    let elapsed: Double?  // 0...1
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(color).frame(width: used > 0 ? max(6, geo.size.width * used) : 0)
                if let elapsed {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.primary.opacity(0.7))
                        .frame(width: 2, height: 11)
                        .offset(x: min(max(geo.size.width * elapsed - 1, 0), geo.size.width - 2))
                }
            }
        }
        .frame(height: 6)
    }
}

/// Compares usage with elapsed time: ahead of the clock is red, behind is
/// green, within 5 points either way is yellow.
enum Pace {
    case under, even, over

    init(usedPercent: Double, elapsed: Double?) {
        if usedPercent >= 100 {
            self = .over
        } else if let elapsed {
            let lead = usedPercent - elapsed * 100
            self = lead > 5 ? .over : lead < -5 ? .under : .even
        } else {
            self = .under  // window not started yet
        }
    }

    var color: Color {
        switch self {
        case .under: return .green
        case .even: return Color(red: 0.95, green: 0.72, blue: 0.1)
        case .over: return .red
        }
    }
}

func elapsedFraction(resetsAt: Date?, length: TimeInterval, now: Date = Date()) -> Double? {
    guard let resetsAt else { return nil }
    return min(max(1 - resetsAt.timeIntervalSince(now) / length, 0), 1)
}

struct ConfirmRow: View {
    let text: String
    let confirm: String
    let action: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(.borderless)
                Button(confirm, action: action).buttonStyle(.borderedProminent).controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Shown when Claude is signed in to an account QuotaSwap has no snapshot of,
/// typically right after "Add account".
struct UnsavedNotice: View {
    let account: String
    let confirming: Bool
    let disabled: Bool
    let ask: () -> Void
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        Notice(color: .accentColor) {
            Text("New account signed in").font(.callout.weight(.semibold))
            Text("Save \(account) to switch to it later and see its usage.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if confirming {
                ConfirmRow(text: "Claude restarts once to capture the login.", confirm: "Save", action: confirm, cancel: cancel)
            } else {
                Button("Save this account", action: ask)
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(disabled)
                    .padding(.top, 2)
            }
        }
    }
}

/// Shown when the `claude` command in Terminal uses another account than Claude.
struct CommandNotice: View {
    let other: String
    let target: String
    let hasSaved: Bool
    let disabled: Bool
    let switchIt: () -> Void
    let signIn: () -> Void

    var body: some View {
        Notice(color: .accentColor) {
            Text("The claude command is signed in as \(other)")
                .font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            if hasSaved {
                Button("Switch it to \(target)", action: switchIt)
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(disabled)
                    .padding(.top, 2)
            } else {
                Text("Sign it in once as \(target) in Terminal. After that it switches along with Claude.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Sign in in Terminal…", action: signIn)
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(disabled)
                    .padding(.top, 2)
            }
        }
    }
}

struct Notice<Content: View>: View {
    let color: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.12)))
    }
}

func percent(_ value: Double?) -> String {
    value.map { "\(Int($0.rounded()))%" } ?? "—"
}

#if DEBUG
/// `QuotaSwap render-preview out.png` (debug builds only): renders the usage
/// bars with fixed sample data so layout changes can be checked without a menu bar.
@MainActor
enum PreviewRenderer {
    static func render(to path: String) -> Int32 {
        let now = Date()
        func window(_ used: Double, resetIn: TimeInterval) -> UsageWindow {
            UsageWindow(utilization: used, resetsAt: now.addingTimeInterval(resetIn))
        }
        let samples: [(String, UsageWindow?, TimeInterval)] = [
            ("5h", window(23, resetIn: 4 * 3600 + 40 * 60), 5 * 3600),
            ("Week", window(24, resetIn: 2 * 86400 + 3 * 3600), 7 * 86400),
            ("5h", UsageWindow(utilization: 0, resetsAt: nil), 5 * 3600),
            ("Week", window(88, resetIn: 86400 + 12 * 3600), 7 * 86400),
            ("5h", window(50, resetIn: 2.5 * 3600), 5 * 3600),
            ("Week", nil, 7 * 86400),
        ]
        let view = VStack(alignment: .leading, spacing: 8) {
            Text("5h 23% · Wk 24%").monospacedDigit()
            ForEach(Array(samples.enumerated()), id: \.offset) { _, s in
                UsageBar(title: s.0, window: s.1, length: s.2, loaded: true, now: now)
            }
            HStack {
                Text("bob@example.com").fontWeight(.medium)
                Spacer()
                Button("Use account") {}
            }
            ConfirmRow(text: "Claude restarts signed in as bob@example.com.", confirm: "Switch", action: {}, cancel: {})
            ConfirmRow(text: "Claude restarts at the sign-in screen. alice@example.com stays saved.",
                       confirm: "Continue", action: {}, cancel: {})
            UnsavedNotice(account: "new@example.com", confirming: false, disabled: false, ask: {}, confirm: {}, cancel: {})
            UnsavedNotice(account: "new@example.com", confirming: true, disabled: false, ask: {}, confirm: {}, cancel: {})
            CommandNotice(other: "alice@example.com", target: "bob@example.com", hasSaved: false, disabled: false,
                          switchIt: {}, signIn: {})
            CommandNotice(other: "alice@example.com", target: "bob@example.com", hasSaved: true, disabled: false,
                          switchIt: {}, signIn: {})
        }
        .padding(14)
        .frame(width: 340)
        .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return 1 }
        return (try? png.write(to: URL(fileURLWithPath: path))) == nil ? 1 : 0
    }

    /// `QuotaSwap render-menubar out.png`: the menu bar label in sample states, on a light
    /// and a dark menu bar, at 4x. A template image is tinted the way the menu bar tints it.
    static func renderMenuBar(to path: String) -> Int32 {
        let samples: [[MenuBarGauge.Line]] = [
            [.init(title: "5h", used: 18, elapsed: 0.16), .init(title: "Wk", used: 24, elapsed: 0.70)],
            [.init(title: "5h", used: 86, elapsed: 0.24), .init(title: "Wk", used: 31, elapsed: 0.39)],
            [.init(title: "5h", used: 100, elapsed: 0.86), .init(title: "Wk", used: 47, elapsed: 0.56)],
            [.init(title: "5h", used: 8, elapsed: 0.07), .init(title: "Wk", used: 91, elapsed: 0.79)],
            [.init(title: "5h", used: 0, elapsed: nil), .init(title: "Wk", used: nil, elapsed: nil)],
        ]
        let images = samples.map(MenuBarGauge.image)
        let scale: CGFloat = 4, pad: CGFloat = 8
        let cell = NSSize(width: (images.map(\.size.width).max() ?? 0) + pad * 2, height: MenuBarGauge.height + pad)
        let size = NSSize(width: cell.width * 2, height: cell.height * CGFloat(images.count))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (col, appearance) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            let dark = appearance == .darkAqua
            let background = dark ? NSColor(white: 0.14, alpha: 1) : NSColor(white: 0.92, alpha: 1)
            background.setFill()
            NSRect(x: cell.width * CGFloat(col), y: 0, width: cell.width, height: size.height).fill()
            for (row, image) in images.enumerated() {
                let origin = NSPoint(x: cell.width * CGFloat(col) + pad,
                                     y: size.height - cell.height * CGFloat(row + 1) + pad / 2)
                NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                    tinted(image, dark: dark).draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        for (image, lines) in zip(images, samples) {
            print("\(MenuBarGauge.accessibilityText(lines)): \(image.size.width)x\(image.size.height) pt, template: \(image.isTemplate)")
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        return (try? png.write(to: URL(fileURLWithPath: path))) == nil ? 1 : 0
    }

    private static func tinted(_ image: NSImage, dark: Bool) -> NSImage {
        guard image.isTemplate else { return image }
        return NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.85).set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}
#endif
