import Foundation
import JavaScriptCore

/// The sign-in of the `claude` command in Terminal. Claude Code keeps it in two places: the
/// "claudeAiOauth" entry of its "Claude Code-credentials" keychain item, which also holds the
/// sign-ins of MCP servers, and "oauthAccount" in ~/.claude.json. A switch replaces those two
/// entries and nothing else. Each saved account's copy lives in a keychain item of QuotaSwap's
/// own, never in a file.
///
/// The desktop app and the command cannot share one sign-in: refreshing a token retires the
/// one before it, so each would keep signing the other out. Each account therefore signs in
/// to the command once, and QuotaSwap picks the sign-in up the next time it looks.
enum CLILogin {
    enum State: Equatable {
        case absent               // the command is not signed in on this Mac
        case signedIn(String)     // account uuid of the stored sign-in
        case unsupported(String)  // a layout QuotaSwap does not know
    }

    static var service: String { Env.vars["QUOTASWAP_CLI_SERVICE"] ?? "Claude Code-credentials" }
    static var savedService: String { Env.vars["QUOTASWAP_CLI_SAVED_SERVICE"] ?? "QuotaSwap: claude command sign-in" }
    private static var user: String { NSUserName() }
    private static let defaultsKey = "switchClaudeCommand"

    /// Whether switching accounts also switches the `claude` command.
    static var isOn: Bool {
        get { Env.defaults.object(forKey: defaultsKey) as? Bool ?? true }
        set { Env.defaults.set(newValue, forKey: defaultsKey) }
    }

    static func state() -> State {
        do {
            guard let item = try loadItem() else { return .absent }
            return state(of: item)
        } catch {
            return .unsupported(error.localizedDescription)
        }
    }

    private static func state(of item: [String: Any]) -> State {
        // Claude Code moves part of an oversized item into "-overflow-a/b" items, sealed with a key.
        if item["keychainOverflow"] != nil { return .unsupported("its sign-in is split across several keychain items") }
        guard let oauth = item["claudeAiOauth"] as? [String: Any] else { return .absent }
        guard let uuid = oauth["accountUuid"] as? String, isUUID(uuid),
              oauth["accessToken"] is String, oauth["refreshToken"] is String else {
            return .unsupported("the stored sign-in has fields QuotaSwap does not know")
        }
        return .signedIn(uuid)
    }

    /// Whether a saved account has its own copy of the command's sign-in.
    static func hasSaved(_ uuid: String?) -> Bool {
        guard let uuid else { return false }
        return loadSaved(uuid)?["claudeAiOauth"] is [String: Any]
    }

    /// Copies the command's sign-in into its account's saved copy, so a token the command
    /// refreshed, or a new sign-in, is kept. Returns the account it belongs to.
    @discardableResult
    static func capture() -> String? {
        guard let item = try? loadItem(), case .signedIn(let uuid) = state(of: item),
              let oauth = item["claudeAiOauth"] as? [String: Any], Profiles.forUUID(uuid) != nil else { return nil }
        var saved = loadSaved(uuid) ?? [:]
        var changed = false
        if !same(saved["claudeAiOauth"], oauth) {
            saved["claudeAiOauth"] = oauth
            changed = true
        }
        if let account = FS.readObject(Env.cliConfig)?["oauthAccount"] as? [String: Any],
           account["accountUuid"] as? String == uuid, !same(saved["oauthAccount"], account) {
            saved["oauthAccount"] = account
            changed = true
        }
        if changed {
            do { try Keychain.write(service: savedService, account: uuid, text: try json(saved)) }
            catch { NSLog("QuotaSwap: could not save the claude command sign-in: %@", error.localizedDescription) }
        }
        return uuid
    }

    /// Signs the command in as `target` when QuotaSwap has its sign-in. The keychain item's
    /// other entries and the rest of ~/.claude.json stay as they are.
    static func switchTo(_ target: Profile, log: Log) throws {
        guard isOn, let uuid = target.uuid else { return }
        guard let item = try loadItem() else { return }  // the command is not in use here
        guard case .signedIn(let current) = state(of: item) else {
            if case .unsupported(let reason) = state(of: item) {
                log("warning: the claude command was left alone: \(reason)")
            }
            return
        }
        capture()
        if current == uuid { return }
        guard let saved = loadSaved(uuid), let oauth = saved["claudeAiOauth"] as? [String: Any] else {
            log("the claude command stays signed in as \(Profiles.forUUID(current)?.email ?? "another account"); sign it in once as \(target.email ?? target.name)")
            return
        }
        var updated = item
        updated["claudeAiOauth"] = oauth
        try Keychain.write(service: service, account: user, text: try json(updated))
        let account = saved["oauthAccount"] as? [String: Any] ?? [
            "accountUuid": uuid, "emailAddress": target.email ?? "",
            "organizationUuid": oauth["organizationUuid"] ?? NSNull(),
        ]
        try JSONText.set("oauthAccount", to: account, in: Env.cliConfig)
        log("signed the claude command in as \(target.email ?? target.name)")
    }

    /// A Terminal window running Claude Code's own sign-in, with the email filled in.
    static func openSignIn(email: String?) throws {
        let dir = FS.fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("QuotaSwap").path
        try FS.makeDir(dir)
        let script = dir + "/Sign in to claude.command"
        let claude = ["/.local/bin/claude", "/.claude/local/claude"].map { Env.home + $0 }
            .first { FS.fm.isExecutableFile(atPath: $0) } ?? "claude"
        var command = "\(quote(claude)) auth login"
        if let email { command += " --email \(quote(email))" }
        let text = """
            #!/bin/zsh -il
            clear
            echo 'QuotaSwap picks this sign-in up the next time you open its menu.'
            echo
            \(command)

            """
        try Data(text.utf8).write(to: URL(fileURLWithPath: script), options: .atomic)
        try FS.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script)
        guard runProcess("/usr/bin/open", ["-a", "Terminal", script]) == 0 else { throw QSError("Could not open Terminal.") }
    }

    // MARK: storage

    private static func loadItem() throws -> [String: Any]? {
        guard let text = try Keychain.read(service: service, account: user) else { return nil }
        guard let object = parse(text) else { throw QSError("its keychain item is not JSON") }
        return object
    }

    private static func loadSaved(_ uuid: String) -> [String: Any]? {
        (try? Keychain.read(service: savedService, account: uuid)).flatMap { $0 }.flatMap(parse)
    }

    private static func parse(_ text: String) -> [String: Any]? {
        if let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        // `security -w` prints a value it cannot show as text in hex.
        guard let data = Data(hex: text) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func json(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private static func same(_ a: Any?, _ b: [String: Any]) -> Bool {
        guard let a = a as? [String: Any] else { return false }
        return NSDictionary(dictionary: a).isEqual(to: b)
    }

    private static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Generic passwords through /usr/bin/security, the tool Claude Code itself uses, so the
/// access list of Claude Code's item already trusts it and macOS asks no questions.
/// QUOTASWAP_KEYCHAIN points every call at a throwaway keychain file for tests.
enum Keychain {
    private static var file: [String] { Env.vars["QUOTASWAP_KEYCHAIN"].map { [$0] } ?? [] }
    private static let notFound: Int32 = 44

    static func read(service: String, account: String) throws -> String? {
        let (status, out) = run(["find-generic-password", "-a", account, "-s", service, "-w"] + file)
        if status == notFound { return nil }
        guard status == 0 else { throw QSError("the keychain could not be read (security exit \(status))") }
        return String(decoding: out, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// Adds or updates the item. Short values go through `security -i` on stdin, which keeps
    /// them out of the process list; `security -i` cuts long lines, so those go as arguments,
    /// as Claude Code does too.
    static func write(service: String, account: String, text: String) throws {
        let hex = Data(text.utf8).map { String(format: "%02x", $0) }.joined()
        let args = ["add-generic-password", "-U", "-a", account, "-s", service, "-X", hex] + file
        let line = args.map { "\"\($0)\"" }.joined(separator: " ") + "\n"
        let (status, _) = line.utf8.count < 4000 ? run(["-i"], input: Data(line.utf8)) : run(args)
        guard status == 0 else { throw QSError("the keychain could not be written (security exit \(status))") }
    }

    private static func run(_ args: [String], input: Data? = nil) -> (Int32, Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = args
        let out = Pipe(), inPipe = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = input == nil ? FileHandle.nullDevice : inPipe
        do { try p.run() } catch { return (-1, Data()) }
        if let input {
            inPipe.fileHandleForWriting.write(input)
            try? inPipe.fileHandleForWriting.close()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, data)
    }
}

/// Edits one top-level key of a JSON file that another program owns. JavaScript's JSON keeps
/// the file's key order and two-space formatting, which JSONSerialization would not.
enum JSONText {
    static func set(_ key: String, to value: Any, in path: String) throws {
        let path = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let data = FS.fm.contents(atPath: path), let text = String(data: data, encoding: .utf8) else {
            throw QSError("Cannot read \(path)")
        }
        let valueJSON = String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]),
                               as: UTF8.self)
        let script = """
            ((text, key, value) => {
              const object = JSON.parse(text)
              if (object === null || typeof object !== 'object' || Array.isArray(object)) throw new Error('not an object')
              object[key] = JSON.parse(value)
              return JSON.stringify(object, null, 2)
            })
            """
        guard let context = JSContext(),
              let result = context.evaluateScript(script)?.call(withArguments: [text, key, valueJSON]),
              context.exception == nil, result.isString, let json = result.toString() else {
            throw QSError("\(path) is not a valid JSON object; it was left alone.")
        }
        let output = json + (text.hasSuffix("\n") ? "\n" : "")
        if output == text { return }
        let mode = (try? FS.fm.attributesOfItem(atPath: path))?[.posixPermissions] as? Int ?? 0o600
        try Data(output.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        try FS.fm.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
    }
}

extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0, hex.allSatisfy(\.isHexDigit) else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}
