import Foundation
import UsageCore

public struct ClientDiagnostics: Codable, Equatable {
    public let lastAttemptAt: Double?
    public let lastQuotaSuccessAt: Double?
    public let lastTokenAttemptAt: Double?
    public let lastTokenSuccessAt: Double?
    public let lastTokenAttemptAccountKey: String?
    public let lastTokenSuccessAccountKey: String?
    public let lastFailureCode: String?
    public let lastTokenErrorCode: String?
    public let consecutiveFailures: Int
    public let consecutiveTokenFailures: Int
    public let nextAttemptAt: Double?
    public let connected: Bool
    public let requestInFlight: Bool
    public let suspended: Bool
}

// All mutable state is confined to the main queue. No model turns are created.
private func forceKill(_ process: Process) {
    #if os(Windows)
    process.terminate()
    #else
    kill(process.processIdentifier, SIGKILL)
    #endif
}

public final class UsageClient {
    private let overrideExecutable: String?
    /// Program and data folder the user chose in Settings (Choose codex.exe… / Choose folder…); nil means detect automatically.
    public var overrides = AgentOverrides.none { didSet { if overrides != oldValue { rejectedExecutables = [] } } }
    private let requestTimeout: Double
    private var lastQuotaSuccessLogged = false
    public var pollInterval: Double
    private let retryBase: Double
    public init(executable: String? = nil, requestTimeout: Double = 20, pollInterval: Double = 60, retryBase: Double = 15) {
        overrideExecutable = executable; self.requestTimeout = requestTimeout; self.pollInterval = pollInterval; self.retryBase = retryBase
    }
    public var onResult: ((LimitsResponse, String) -> Void)?
    public var onTokens: ((Double?, String) -> Void)?
    public var onDiagnostics: ((ClientDiagnostics) -> Void)?
    private var pendingTokenAccount: String?
    public var onFailure: ((String) -> Void)?
    /// Called for the app server's model-reroute notification (requested model, served model, reason).
    public var onReroute: ((String?, String?, String?) -> Void)?
    private var process: Process?
    private let pidLock = NSLock()
    private var childPid: Int32?
    /// Process id of the running Codex child, safe to read from any thread (for a signal handler that must stop it).
    public var childProcessID: Int32? { pidLock.lock(); defer { pidLock.unlock() }; return childPid }
    private func setChildPid(_ pid: Int32?) { pidLock.lock(); childPid = pid; pidLock.unlock() }
    private var input: Pipe?
    private var output: Pipe?
    private var buffer = Data()
    private var generation = UUID()
    private var ready = false
    private var inFlight = false
    private var accountIdentity: String?
    private var timeout: Timer?
    private var retryTimer: Timer?
    private var failures = 0
    private var tokenFailures = 0
    private var suspended = false
    private var stopping = false
    public private(set) var executable: String?
    private var lastAttemptAt: Double?
    private var lastQuotaSuccessAt: Double?
    private var lastTokenAttemptAt: Double?
    private var lastTokenSuccessAt: Double?
    private var lastTokenAttemptAccountKey: String?
    private var lastTokenSuccessAccountKey: String?
    private var lastFailureCode: String?
    private var lastTokenErrorCode: String?
    private var nextAttemptAt: Double?
    /// Programs that exited or hung up before they answered `initialize` in this run: not a Codex app server (a helper program, a stub, a
    /// wrong version). They are skipped so the next candidate is tried at once; when none is left the failure is `clientUnusable`.
    private var rejectedExecutables = Set<String>()
    private var stderrBuffer = Data()
    private var log: AppLog { AppLog.shared }

    public var diagnostics: ClientDiagnostics {
        ClientDiagnostics(lastAttemptAt: lastAttemptAt, lastQuotaSuccessAt: lastQuotaSuccessAt,
                          lastTokenAttemptAt: lastTokenAttemptAt, lastTokenSuccessAt: lastTokenSuccessAt,
                          lastTokenAttemptAccountKey: lastTokenAttemptAccountKey,
                          lastTokenSuccessAccountKey: lastTokenSuccessAccountKey,
                          lastFailureCode: lastFailureCode, lastTokenErrorCode: lastTokenErrorCode,
                          consecutiveFailures: failures, consecutiveTokenFailures: tokenFailures,
                          nextAttemptAt: nextAttemptAt,
                          connected: process?.isRunning == true && ready, requestInFlight: inFlight,
                          suspended: suspended)
    }

    public func refresh() {
        guard !suspended, !stopping, !inFlight else { return }
        retryTimer?.invalidate(); retryTimer = nil
        nextAttemptAt = nil; lastAttemptAt = Date().timeIntervalSince1970; publishDiagnostics()
        if process == nil { start(); return }
        guard ready else { return }
        inFlight = true; publishDiagnostics()
        armTimeout()
        accountReadDone = false; heldLimits = nil
        // Ask for limits first: current Codex app servers do not answer account/read until another
        // request has been handled, and limits already carry the account ID.
        send(["id": 3, "method": "account/rateLimits/read", "params": [:]])
        send(["id": 2, "method": "account/read", "params": [:]])
    }
    public func suspend() { suspended = true; disconnect(); retryTimer?.invalidate(); nextAttemptAt = nil; publishDiagnostics() }
    public func resume() { suspended = false; rejectedExecutables = []; publishDiagnostics(); refresh() }
    public func stop() {
        stopping = true; retryTimer?.invalidate()
        let child = process
        disconnect()
        // Complete shutdown before the application's run loop exits.
        if let child {
            let deadline = Date().addingTimeInterval(2)
            while child.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
            if child.isRunning { forceKill(child); child.waitUntilExit() }
        }
    }

    /// Known Codex CLI locations, most specific first. Newer ChatGPT desktop builds ship the CLI under
    /// `Resources/codex-cli/` instead of `Resources/codex`.
    public static func executableCandidates(environment env: [String: String], home: String,
                                            listDirectory: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }) -> [String] {
        let bundles = ["/Applications", home + "/Applications"].flatMap { root in
            ["Codex.app", "ChatGPT.app"].flatMap { app in
                ["\(root)/\(app)/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                 "\(root)/\(app)/Contents/Resources/codex-cli/bin/codex",
                 "\(root)/\(app)/Contents/Resources/codex"]
            }
        }
        #if os(Windows)
        return windowsCandidates(environment: env, home: home, listDirectory: listDirectory)
        #else
        let overrides = [env["QUOTAPILOT_CODEX_PATH"], env["CODEX_USAGE_CODEX_PATH"]].compactMap { $0 }
        // An explicit program (QUOTAPILOT_CODEX_PATH) is the only candidate: when it is missing, Codex is missing, with no fallback to the apps.
        // It returns before any discovery, so no folder of the machine is listed.
        if !overrides.isEmpty { return overrides }
        let pathEntries = (env["PATH"] ?? "").split(separator: ":").map { String($0) + "/codex" }
        let common = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", home + "/.local/bin/codex", home + "/.npm-global/bin/codex"]
        // A menu bar app started by the system has a minimal PATH, so Node version managers are looked up by location.
        let managers = ["/.volta/bin", "/.bun/bin", "/Library/pnpm", "/.local/share/pnpm", "/.local/share/mise/shims", "/.asdf/shims",
                        "/.local/share/fnm/aliases/default/bin",
                        "/Library/Application Support/fnm/aliases/default/bin"].map { home + $0 + "/codex" }
        let nvm = newestFirst(listDirectory(home + "/.nvm/versions/node")).map { home + "/.nvm/versions/node/" + $0 + "/bin/codex" }
        let fnm = [home + "/.fnm/node-versions", home + "/Library/Application Support/fnm/node-versions"].flatMap { root in
            newestFirst(listDirectory(root)).map { root + "/" + $0 + "/installation/bin/codex" }
        }
        return bundles + pathEntries + common + managers + nvm + fnm
        #endif
    }

    /// Windows: npm installs Codex as `codex.cmd` (a Node wrapper) next to `node_modules\\@openai\\codex`, whose
    /// `vendor\\<target>\\codex\\codex.exe` is the native binary that `app-server` needs; winget and Scoop put
    /// a `codex.exe` link or shim in their own folders, which a tray app's PATH may not contain yet.
    /// Compiled on every platform so it can be tested on macOS and Linux.
    public static func windowsCandidates(environment env: [String: String], home: String,
                                         listDirectory: (String) -> [String]) -> [String] {
        let overrides = [env["QUOTAPILOT_CODEX_PATH"], env["CODEX_USAGE_CODEX_PATH"]].compactMap { $0 }
        if !overrides.isEmpty { return overrides }   // explicit program: the only candidate, returned before any folder is listed
        let pathDirs = (env["PATH"] ?? env["Path"] ?? "").split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.map { $0.hasSuffix("\\") ? String($0.dropLast()) : $0 }
        let appData = env["APPDATA"] ?? home + "\\AppData\\Roaming"
        let localAppData = env["LOCALAPPDATA"] ?? home + "\\AppData\\Local"
        // Folders that may hold an npm-style `node_modules\\@openai\\codex` (npm global prefix, nvm-windows, Volta, pnpm).
        let npmRoots = [appData + "\\npm"] + pathDirs + [localAppData + "\\pnpm", localAppData + "\\Volta\\tools\\image\\packages\\@openai\\codex"]
        var vendored: [String] = []
        for root in npmRoots {
            let package = root.hasSuffix("@openai\\codex") ? root : root + "\\node_modules\\@openai\\codex"
            // Older packages: vendor\\<target>\\codex\\codex.exe. Newer ones also nest a per-platform package.
            for base in [package] + listDirectory(package + "\\node_modules\\@openai").map({ package + "\\node_modules\\@openai\\" + $0 }) {
                for target in preferredWindowsTargets(listDirectory(base + "\\vendor")) {
                    vendored.append(base + "\\vendor\\" + target + "\\codex\\codex.exe")
                    vendored.append(base + "\\vendor\\" + target + "\\codex.exe")
                }
            }
        }
        let onPath = pathDirs.map { $0 + "\\codex.exe" }
        let managers = [localAppData + "\\Microsoft\\WinGet\\Links\\codex.exe", home + "\\scoop\\shims\\codex.exe",
                        localAppData + "\\Programs\\codex\\codex.exe", appData + "\\npm\\codex.exe"]
        var seen = Set<String>()
        return (onPath + vendored + managers).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Windows vendor folder names, the machine's own architecture first (x64 before arm64 unless on ARM).
    static func preferredWindowsTargets(_ names: [String]) -> [String] {
        let windows = names.filter { $0.lowercased().contains("windows") || $0.lowercased().contains("win32") }
        #if arch(arm64)
        let first = "aarch64"
        #else
        let first = "x86_64"
        #endif
        return windows.sorted { ($0.hasPrefix(first) ? 0 : 1, $0) < ($1.hasPrefix(first) ? 0 : 1, $1) }
    }

    /// Version folder names such as `v20.11.1`, newest first. Numeric compare, so v10 sorts above v9.
    public static func newestFirst(_ versions: [String]) -> [String] {
        func parts(_ name: String) -> [Int] {
            name.drop { $0 == "v" || $0 == "V" }.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        return versions.sorted { a, b in
            let (x, y) = (parts(a), parts(b))
            for i in 0..<max(x.count, y.count) {
                let (p, q) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
                if p != q { return p > q }
            }
            return a < b
        }
    }

    /// PATH for the Codex child: its own folder first, then the inherited PATH. An npm-installed Codex under
    /// nvm, fnm, pnpm or bun is a `#!/usr/bin/env node` script, and a menu bar app's PATH does not contain `node`.
    public static func childPath(executable: String, inheritedPath: String?) -> String {
        let folder = (executable as NSString).deletingLastPathComponent
        guard let inherited = inheritedPath, !inherited.isEmpty else { return folder }
        return folder + ":" + inherited
    }

    /// The folder chosen by hand, only when it exists. A missing one is not passed on: Codex would start with an empty login.
    private var validCodexHome: String? {
        guard let home = overrides.codexHome else { return nil }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: home, isDirectory: &isDirectory) && isDirectory.boolValue ? home : nil
    }

    private func start() {
        let environment = ProcessInfo.processInfo.environment
        let located = ProgramLocator.codex(environment: environment, home: NSHomeDirectory(), overrides: overrides, rejected: rejectedExecutables)
        log.debug("codex.candidates", ["found": String(located.searched.filter { $0.exists }.count), "rejected": String(rejectedExecutables.count)])
        guard let path = Self.pickProgram(explicit: overrideExecutable, located: located, rejected: rejectedExecutables) else {
            let code = rejectedExecutables.isEmpty ? "clientMissing" : "clientUnusable"
            log.warn("codex.noProgram", ["code": code, "checked": String(located.searched.count)])
            fail(code); return
        }
        executable = path
        log.info("codex.program.chosen", ["path": path, "source": located.searched.first { $0.path == path }?.source ?? "given"])
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        // A Codex program that exits at once must make the write below throw (EPIPE, a normal failed start), not kill this process with SIGPIPE.
        #if canImport(Darwin)
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        #elseif !os(Windows)
        signal(SIGPIPE, SIG_IGN)
        #endif
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["app-server", "--stdio"]
        p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        #if !os(Windows)
        var childEnvironment = environment
        childEnvironment["PATH"] = Self.childPath(executable: path, inheritedPath: environment["PATH"])
        if let home = validCodexHome { childEnvironment["CODEX_HOME"] = home }
        p.environment = childEnvironment
        #else
        if let home = validCodexHome { var childEnvironment = environment; childEnvironment["CODEX_HOME"] = home; p.environment = childEnvironment }
        #endif
        p.standardInput = stdin; p.standardOutput = stdout
        // The first lines of the program's own error output go to the log when it exits early, so "why did it stop" can be answered.
        let stderr = Pipe(); p.standardError = stderr; stderrBuffer = Data()
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { guard let self, self.stderrBuffer.count < 2048 else { return }; self.stderrBuffer.append(data.prefix(2048 - self.stderrBuffer.count)) }
        }
        generation = UUID(); let token = generation
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                if data.isEmpty { self.startupAware("disconnected", exitCode: nil); return }
                self.receive(data)
            }
        }
        p.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.startupAware("serviceStopped", exitCode: status)
            }
        }
        process = p; input = stdin; output = stdout; inFlight = true; publishDiagnostics()
        do {
            try p.run()
            setChildPid(p.processIdentifier)
            armTimeout()
            let hello: [String: Any] = ["id": 1, "method": "initialize", "params": [
                "clientInfo": ["name": "quotapilot", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"],
                "capabilities": [:]]]
            var line = try JSONSerialization.data(withJSONObject: hello); line.append(10)
            try input?.fileHandleForWriting.write(contentsOf: line)   // a failed first write is a failed start: same path as `p.run()` failing
            log.debug("codex.appserver.started", ["pid": String(p.processIdentifier)])
        } catch {
            rejectedExecutables.insert(path)
            log.error("codex.appserver.startFailed", ["path": path, "error": String(describing: type(of: error))])
            fail(usableCandidatesRemain() ? "startFailed" : "clientUnusable"); if usableCandidatesRemain() { schedule(after: 0.5) }
        }
    }

    /// The one candidate sequence: the program given at creation (when it can run), then what the locator found, and in both cases
    /// never a program that was already set aside in this run.
    static func pickProgram(explicit: String?, located: ProgramLocation, rejected: Set<String>,
                            isRunnable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        if let explicit, isRunnable(explicit), !rejected.contains(explicit) { return explicit }
        return located.searched.first { $0.exists && !rejected.contains($0.path) }?.path
    }

    private func usableCandidatesRemain() -> Bool {
        let located = ProgramLocator.codex(environment: ProcessInfo.processInfo.environment, home: NSHomeDirectory(), overrides: overrides, rejected: rejectedExecutables)
        return Self.pickProgram(explicit: overrideExecutable, located: located, rejected: rejectedExecutables) != nil
    }

    /// What the program's error output was about, from a fixed list. The text itself is never logged: it can hold anything.
    static func stderrKind(_ data: Data) -> String {
        guard !data.isEmpty else { return "none" }
        let text = (String(data: data, encoding: .utf8) ?? "").lowercased()
        for (needle, kind) in [("not found", "notFound"), ("no such file", "notFound"), ("permission denied", "permissionDenied"),
                               ("usage", "usage"), ("unrecognized", "usage"), ("unknown option", "usage"), ("unknown command", "usage"),
                               ("login", "login"), ("auth", "login"), ("network", "network"), ("panic", "crash")]
            where text.contains(needle) { return kind }
        return "other"
    }

    /// The app server went away. Before it answered `initialize` it never worked: the program is set aside and the next one is tried
    /// at once (or `clientUnusable` is reported when none is left). Afterwards it is an ordinary disconnect and the usual retry applies.
    private func startupAware(_ code: String, exitCode: Int32?) {
        // The pipe closing and the exit status arrive separately, and the error output a moment later: wait briefly so the log has all three.
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.generation == token else { return }
            let status = exitCode ?? (self.process.flatMap { $0.isRunning ? nil : $0.terminationStatus })
            self.handleExit(code, exitCode: status)
        }
    }

    private func handleExit(_ code: String, exitCode: Int32?) {
        let neverReady = !ready, path = executable ?? "-"
        log.warn("codex.appserver.exited", ["code": code, "exit": exitCode.map(String.init) ?? "-", "ready": String(!neverReady), "path": path,
                                            "stderrKind": Self.stderrKind(stderrBuffer), "stderrBytes": String(stderrBuffer.count)])
        guard neverReady, executable != nil else { fail(code); return }
        rejectedExecutables.insert(path)
        let more = usableCandidatesRemain()
        fail(more ? code : "clientUnusable")
        if more { schedule(after: 0.5) }
    }
    private func send(_ object: [String: Any]) {
        do {
            var data = try JSONSerialization.data(withJSONObject: object); data.append(10)
            try input?.fileHandleForWriting.write(contentsOf: data)
        } catch { fail("sendFailed") }
    }
    private var heldLimits: LimitsResponse?
    private var accountReadDone = false

    /// Whether a successful limits read is written to the log: the first one, and the first one after a failure.
    static func shouldLogLimitsRead(alreadyLogged: Bool, afterFailure: Bool) -> Bool { !alreadyLogged || afterFailure }

    private func deliver(_ limits: LimitsResponse) {
        guard let identity = Self.identity(limits.accountId).map({ Self.hash($0) }) ?? accountIdentity else {
            fail("loginRequired"); return
        }
        let afterFailure = failures > 0 || lastFailureCode != nil
        timeout?.invalidate(); failures = 0; lastFailureCode = nil
        lastQuotaSuccessAt = Date().timeIntervalSince1970
        // Success is logged so a support log shows that limits arrived (no values, no account), but only the first one after the start and the
        // first one after a failure: a line on every poll (about once a minute) would push the useful history out of the rotating log.
        if Self.shouldLogLimitsRead(alreadyLogged: lastQuotaSuccessLogged, afterFailure: afterFailure) {
            log.info("codex.limits.read", ["first": String(lastQuotaSuccessLogged == false), "afterFailure": String(afterFailure)])
        }
        lastQuotaSuccessLogged = true
        pendingTokenAccount = identity
        onResult?(limits, identity); publishDiagnostics()
        armTimeout()
        lastTokenAttemptAt = Date().timeIntervalSince1970
        lastTokenAttemptAccountKey = identity
        lastTokenErrorCode = nil; publishDiagnostics()
        send(["id": 4, "method": "account/usage/read", "params": [:]])
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        guard buffer.count < 8 * 1024 * 1024 else { fail("responseTooLarge"); return }
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer.prefix(upTo: newline); buffer.removeSubrange(...newline)
            guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { log.debug("codex.parse.skipped", ["bytes": String(line.count)]); continue }
            if json["id"] == nil, let method = json["method"] as? String, method.lowercased().contains("reroute") {
                let params = json["params"] as? [String: Any] ?? [:]
                let reason = (params["reason"] as? String) ?? ((params["reason"] as? [String: Any])?["type"] as? String)
                onReroute?(params["fromModel"] as? String ?? params["from_model"] as? String,
                           params["toModel"] as? String ?? params["to_model"] as? String ?? params["model"] as? String, reason)
                continue
            }
            // Ignore other notifications and server requests: this client only reads account limits.
            guard let id = json["id"] as? Int, (1...4).contains(id) else { continue }
            if id == 4, pendingTokenAccount != nil, json["error"] != nil { finishTokens(nil, errorCode: "tokenReadFailed"); continue }
            if json["error"] != nil {
                log.warn("codex.read.error", ["id": String(id)])
                // An error answer to `initialize` means this program is not a usable app server: set it aside and move to the next one,
                // exactly as for an exit before `initialize`.
                if id == 1, !ready, executable != nil { handleExit("readFailed", exitCode: nil); return }
                fail("readFailed"); return
            }
            guard let result = json["result"] as? [String: Any] else {
                if id == 4 { finishTokens(nil, errorCode: "invalidTokenResponse") }; continue
            }
            switch id {
            case 1:
                timeout?.invalidate(); ready = true; inFlight = false
                log.info("codex.appserver.ready", ["path": executable ?? "-"])
                publishDiagnostics()
                send(["method": "initialized"]); refresh()
            case 2:
                let account = result["account"] as? [String: Any]
                let identity = Self.identity(account?["id"] as? String) ?? Self.identity(account?["email"] as? String)
                accountIdentity = identity.map { Self.hash($0) }
                accountReadDone = true
                // Limits that arrived first without an account ID were held for this identity.
                if let held = heldLimits { heldLimits = nil; deliver(held) }
            case 3:
                guard let bytes = try? JSONSerialization.data(withJSONObject: result),
                      let limits = try? JSONDecoder().decode(LimitsResponse.self, from: bytes) else { fail("invalidQuota"); return }
                if Self.identity(limits.accountId) == nil && !accountReadDone { heldLimits = limits; continue }
                deliver(limits)
            case 4:
                let bytes = try? JSONSerialization.data(withJSONObject: result)
                let usage = bytes.flatMap { try? JSONDecoder().decode(TokenUsageResponse.self, from: $0) }
                finishTokens(usage?.summary?.lifetimeTokens, errorCode: usage?.summary?.lifetimeTokens == nil ? "tokenUnavailable" : nil)
            default: break
            }
        }
    }
    private func finishTokens(_ total: Double?, errorCode: String? = nil) {
        guard let account = pendingTokenAccount else { return }
        pendingTokenAccount = nil; timeout?.invalidate(); inFlight = false
        let validTotal = total.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        if validTotal != nil {
            lastTokenSuccessAt = Date().timeIntervalSince1970; lastTokenErrorCode = nil; tokenFailures = 0
            lastTokenSuccessAccountKey = account
        } else {
            lastTokenErrorCode = errorCode ?? "invalidTokenCount"; tokenFailures += 1
        }
        onTokens?(validTotal, account)
        schedule(after: pollInterval)
    }
    /// An account identity as the response gave it: trimmed, and absent when it is empty or only whitespace (a blank id must never become an
    /// account of its own, nor take precedence over the email or the separately read account).
    static func identity(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
    private static func hash(_ value: String) -> String {
        Portable.sha256Hex(value)
    }
    private func armTimeout() {
        timeout?.invalidate()
        let timer = Timer(fire: Date(timeIntervalSinceNow: requestTimeout), interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.pendingTokenAccount != nil {
                self.finishTokens(nil, errorCode: "tokenTimeout")
                self.disconnect() // Tokens are optional; a token timeout must not invalidate fresh quota.
            } else if !self.ready { self.startupAware("timeout", exitCode: nil) } else { self.fail("timeout") }
        }
        // Common modes, so the timeout still fires while a menu is open or a window is being dragged.
        // An explicit fire date: on Linux, Timer(timeInterval:) fires immediately instead of after the interval.
        RunLoop.main.add(timer, forMode: .common)
        timeout = timer
    }
    private func fail(_ message: String) {
        guard !stopping, !suspended else { return }
        log.warn("codex.failure", ["code": message, "attempt": String(failures + 1)])
        if pendingTokenAccount != nil { finishTokens(nil, errorCode: message) }
        disconnect(); failures += 1; lastFailureCode = message; onFailure?(message)
        schedule(after: min(300, retryBase * pow(2, Double(min(failures-1, 5)))))
    }
    private func schedule(after interval: Double) {
        retryTimer?.invalidate()
        nextAttemptAt = Date().timeIntervalSince1970 + interval
        publishDiagnostics()
        let timer = Timer(fire: Date(timeIntervalSinceNow: interval), interval: 0, repeats: false) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        retryTimer = timer
    }
    private func disconnect() {
        generation = UUID(); timeout?.invalidate()
        output?.fileHandleForReading.readabilityHandler = nil
        let old = process; old?.terminationHandler = nil
        try? input?.fileHandleForWriting.close()
        if let old, old.isRunning {
            old.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now()+2) {
                if old.isRunning { forceKill(old) }
            }
        }
        setChildPid(nil); pendingTokenAccount = nil; process = nil; input = nil; output = nil; ready = false; inFlight = false; buffer = Data()
        publishDiagnostics()
    }
    private func publishDiagnostics() {
        onDiagnostics?(diagnostics)
    }
}
