import AppKit
import Foundation

@MainActor
final class AppModel: ObservableObject {
    struct Row: Identifiable {
        let profile: Profile
        var usage: Usage?
        var error: String?
        var loading = false
        var id: String { profile.name }
    }

    enum Action: Equatable {
        case switchTo(String)
        case switchCommand(String)  // the claude command only; the app keeps running
        case save
        case add
    }

    /// What the `claude` command in Terminal is signed in as.
    struct CommandStatus: Equatable {
        var state: CLILogin.State = .absent
        var saved: Set<String> = []  // accounts QuotaSwap holds the command's sign-in for
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var currentUUID: String?
    @Published private(set) var unsavedAccount: String?  // signed in but no snapshot yet
    @Published private(set) var failedChecks: [CheckResult] = []
    @Published private(set) var claudeVersion: String?
    @Published private(set) var busy: String?
    @Published private(set) var loginItem = LoginItem.state
    @Published private(set) var showGitHistory: Bool?  // nil without Claude Code on this Mac
    @Published private(set) var command = CommandStatus()
    @Published private(set) var switchesCommand = CLILogin.isOn
    @Published var message: String?
    @Published var pending: Action?

    private var lastUsageFetch = Date.distantPast
    /// When usage last came back successfully, shown in the menu header.
    @Published private(set) var lastUpdated: Date?
    private var timer: Timer?
    private var isGitHistoryInstalled = false

    init() {
        refresh(force: true)
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(force: true)
                self?.syncOtherAccounts()
            }
        }
    }

    var blocked: Bool { !failedChecks.isEmpty }
    var currentRow: Row? { rows.first { $0.profile.uuid == currentUUID } }

    /// Reloads local state; refetches usage when forced or older than a minute.
    func refresh(force: Bool = false) {
        guard busy == nil else { return }
        reloadLocal()
        runSelfCheck(force: force)
        refreshCommand()
        if force || Date().timeIntervalSince(lastUsageFetch) > 5 { refreshUsage() }
    }

    private var selfCheckRunning = false
    private var lastSelfCheck = Date.distantPast

    /// The self-check parses every session file and takes about a second, so it runs off the
    /// main thread and the menu opens at once. Operations that write run it again first anyway.
    private func runSelfCheck(force: Bool) {
        guard !selfCheckRunning, force || Date().timeIntervalSince(lastSelfCheck) > 30 else { return }
        selfCheckRunning = true
        lastSelfCheck = Date()
        Task.detached { [weak self] in
            let failed = SelfCheck.run().filter { !$0.ok }
            await self?.applySelfCheck(failed)
        }
    }

    private func applySelfCheck(_ failed: [CheckResult]) {
        failedChecks = failed
        selfCheckRunning = false
    }

    private var syncRunning = false

    /// Keeps the other accounts' Code session lists current between switches. Claude stays open.
    private func syncOtherAccounts() {
        guard busy == nil, !syncRunning else { return }
        syncRunning = true
        Task.detached { [weak self] in
            do {
                try SelfCheck.requirePassing()
                try SessionSync.runInBackground(log: { NSLog("QuotaSwap: %@", $0) })
            } catch {
                NSLog("QuotaSwap: background session sync skipped: %@", error.localizedDescription)
            }
            await self?.syncFinished()
        }
    }

    private func syncFinished() { syncRunning = false }

    private var commandRunning = false

    /// Picks up a sign-in made in Terminal and notes which account the command uses. A few
    /// calls to /usr/bin/security, so it runs off the main thread like the self-check.
    private func refreshCommand() {
        guard !commandRunning else { return }
        commandRunning = true
        Task.detached { [weak self] in
            CLILogin.capture()
            let status = CommandStatus(state: CLILogin.state(),
                                       saved: Set(Profiles.all().compactMap(\.uuid).filter(CLILogin.hasSaved)))
            await self?.applyCommand(status)
        }
    }

    private func applyCommand(_ status: CommandStatus) {
        command = status
        commandRunning = false
    }

    /// The account the command is signed in as, when switching is on and it is not the app's.
    var commandOtherAccount: String? {
        guard switchesCommand, case .signedIn(let uuid) = command.state, let current = currentRow,
              uuid != current.profile.uuid else { return nil }
        return uuid
    }

    /// Opening the menu is a request for current numbers, so refresh unless that just happened.
    func menuOpened() {
        refresh()
    }

    private func reloadLocal() {
        let cfg = try? ClaudeConfig.read()
        currentUUID = cfg?["lastKnownAccountUuid"] as? String
        let signedIn = cfg.map(ClaudeConfig.isSignedIn) ?? false
        let previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        rows = Profiles.all().map { p in
            var row = Row(profile: p)
            row.usage = previous[p.name]?.usage
            row.error = previous[p.name]?.error
            return row
        }
        unsavedAccount = signedIn && Profiles.forUUID(currentUUID) == nil
            ? (EmailDetector.email(for: currentUUID) ?? currentUUID ?? "unknown account") : nil

        loginItem = LoginItem.state
        claudeVersion = ClaudeApp.version

        showGitHistory = GitHistoryMod.isAvailable ? GitHistoryMod.isOn : nil
        if showGitHistory != nil && !isGitHistoryInstalled {
            isGitHistoryInstalled = true
            do { try GitHistoryMod.install(enable: false, log: { NSLog("%@", $0) }) } catch { message = error.localizedDescription }
        }
    }

    private func refreshUsage() {
        lastUsageFetch = Date()
        let current = currentUUID
        let profiles = rows.map(\.profile)
        for i in rows.indices { rows[i].loading = true }
        Task.detached { [weak self] in
            await withTaskGroup(of: (String, Usage?, String?).self) { group in
                for p in profiles {
                    group.addTask {
                        do { return (p.name, try await UsageClient.fetch(for: p, current: p.uuid == current), nil) }
                        catch { return (p.name, nil, error.localizedDescription) }
                    }
                }
                for await (name, usage, error) in group {
                    await self?.applyUsage(name: name, usage: usage, error: error)
                }
            }
        }
    }

    private func applyUsage(name: String, usage: Usage?, error: String?) {
        guard let i = rows.firstIndex(where: { $0.id == name }) else { return }
        rows[i].loading = false
        rows[i].error = error
        if let usage {
            rows[i].usage = usage  // keep the last good numbers on failure
            lastUpdated = usage.fetchedAt
        }
    }

    var refreshing: Bool { rows.contains(where: \.loading) }

    // MARK: actions

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
        } catch {
            if LoginItem.state != .needsApproval { message = error.localizedDescription }
        }
        loginItem = LoginItem.state
        if enabled && loginItem == .needsApproval {
            message = LoginItem.approvalHint
            LoginItem.openSystemSettings()
        }
    }

    func setShowGitHistory(_ on: Bool) {
        do { try GitHistoryMod.set(on, log: { NSLog("%@", $0) }) } catch { message = error.localizedDescription }
        showGitHistory = GitHistoryMod.isOn
    }

    func setSwitchesCommand(_ on: Bool) {
        CLILogin.isOn = on
        switchesCommand = on
    }

    func signInCommand() {
        do { try CLILogin.openSignIn(email: currentRow?.profile.email) } catch { message = error.localizedDescription }
    }

    func perform(_ action: Action) {
        pending = nil
        message = nil
        switch action {
        case .switchTo(let name): busy = "Switching to \(rows.first { $0.id == name }?.profile.email ?? name) ..."
        case .switchCommand(let name): busy = "Switching the claude command to \(rows.first { $0.id == name }?.profile.email ?? name) ..."
        case .save: busy = "Saving the signed-in account ..."
        case .add: busy = "Signing Claude out locally ..."
        }
        Task.detached { [weak self] in
            let lines = LineBuffer()
            var failure: String?
            do {
                switch action {
                case .switchTo(let name):
                    guard let profile = Profiles.load(name) else { throw QSError("Account '\(name)' no longer exists.") }
                    try Accounts.use(profile, log: lines.append)
                case .switchCommand(let name):
                    guard let profile = Profiles.load(name) else { throw QSError("Account '\(name)' no longer exists.") }
                    try CLILogin.switchTo(profile, log: lines.append)
                case .save:
                    try Accounts.save(name: nil, log: lines.append)
                case .add:
                    try Accounts.add(log: lines.append)
                }
            } catch {
                failure = error.localizedDescription
            }
            let summary = failure ?? Self.summary(for: action, log: lines.all)
            await self?.finish(message: summary)
        }
    }

    nonisolated private static func summary(for action: Action, log: [String]) -> String {
        switch action {
        case .add: return "Sign in to the new account in Claude, then come back here to save it."
        case .switchTo(let name):
            let who = Profiles.load(name).map { $0.email ?? $0.name } ?? name
            if log.contains(where: { $0.contains("already signed in") }) { return "\(who) is already active." }
            return log.contains { $0.contains("signed the claude command in") }
                ? "Switched to \(who) in Claude and in the claude command." : "Switched to \(who)."
        case .switchCommand(let name):
            let who = Profiles.load(name).map { $0.email ?? $0.name } ?? name
            return "The claude command is now signed in as \(who). Sessions already running follow when they next renew their sign-in."
        case .save:
            let who = Profiles.forUUID(ClaudeConfig.currentUUID()).map { $0.email ?? $0.name } ?? "the account"
            return "Saved \(who)."
        }
    }

    private func finish(message: String) {
        busy = nil
        self.message = message
        refresh(force: true)
    }
}

/// Collects log lines from a background operation.
final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}
