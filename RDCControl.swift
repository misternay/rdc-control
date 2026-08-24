import Cocoa

// RDCControl — a tiny menu-bar controller for the Remote Desktop Commander
// device agent on macOS. It starts, stops and reports the state of the
// launchd service that keeps the agent reachable.
//
// Design: no network listener, no stored credentials, no privilege elevation.
// Everything runs as the current user inside the per-user launchd domain.

// MARK: - Configuration

enum Config {
    /// Label of the launchd agent that runs `desktop-commander remote`.
    static let serviceLabel = "com.desktopcommander.device"

    /// Path to the LaunchAgent plist for the service.
    static let plistPath = NSHomeDirectory() + "/Library/LaunchAgents/" + serviceLabel + ".plist"

    /// Where the device agent writes its log.
    static let logPath = NSHomeDirectory() + "/Library/Logs/desktop-commander-device.log"

    /// Per-user launchd domain, e.g. "gui/501".
    static let domain = "gui/" + String(getuid())

    static let refreshInterval: TimeInterval = 5

    static let dashboardURL = URL(string: "https://mcp.desktopcommander.app")!
    static let verifyURL = URL(string: "https://mcp.desktopcommander.app/device/verify")!
}

// MARK: - Models

enum ServiceState { case running, stopped }

struct ServiceStatus {
    var state: ServiceState
    var pid: String
}

struct DeviceInfo {
    var user = "—"
    var deviceName = "—"
    var isOnline: Bool?
    var pendingPairingCode: String?
}

struct CommandResult {
    let succeeded: Bool
    let stdout: String
    let stderr: String
}

// MARK: - Errors

enum ServiceError: LocalizedError {
    case startFailed(String)
    case stopFailed(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .startFailed(let detail): return "Start failed: \(detail)"
        case .stopFailed(let detail): return "Stop failed: \(detail)"
        case .timedOut: return "Operation timed out"
        }
    }
}

// MARK: - ServiceController (logic, no UI)

final class ServiceController {
    func currentStatus() -> ServiceStatus {
        let result = runLaunchctl(["print", "\(Config.domain)/\(Config.serviceLabel)"])
        guard result.succeeded, result.stdout.contains("state = running") else {
            return ServiceStatus(state: .stopped, pid: "—")
        }
        return ServiceStatus(state: .running, pid: extractPID(from: result.stdout))
    }

    func start() throws {
        if currentStatus().state == .running { return }
        let result = runLaunchctl(["bootstrap", Config.domain, Config.plistPath])
        let status = waitFor(.running)
        if status.state != .running {
            throw ServiceError.startFailed(result.stderr.trimmed.isEmpty ? result.stdout.trimmed : result.stderr.trimmed)
        }
    }

    func stop() throws {
        if currentStatus().state == .stopped { return }
        let result = runLaunchctl(["bootout", "\(Config.domain)/\(Config.serviceLabel)"])
        if !result.succeeded {
            let detail = result.stderr + result.stdout
            // "No such process" means the service is already gone.
            if !detail.contains("No such process") {
                throw ServiceError.stopFailed(detail.trimmed)
            }
        }
        let status = waitFor(.stopped)
        if status.state != .stopped { throw ServiceError.timedOut }
    }

    func restart() throws {
        try? stop()
        try start()
    }

    func deviceInfo() -> DeviceInfo {
        let log = loadLogTail()
        var info = DeviceInfo()
        info.user = value(after: "User: ", in: log) ?? "—"
        info.deviceName = value(after: "Device Name: ", in: log) ?? "—"
        var online: Bool?
        for line in log.split(separator: "\n") {
            if line.contains("Device marked as online") { online = true }
            else if line.contains("Device marked as offline") { online = false }
        }
        info.isOnline = online
        info.pendingPairingCode = pendingCode(in: log)
        return info
    }

    // MARK: launchctl

    private func runLaunchctl(_ args: [String]) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do { try process.run() } catch { return CommandResult(succeeded: false, stdout: "", stderr: "\(error)") }
        process.waitUntilExit()
        let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return CommandResult(succeeded: process.terminationStatus == 0, stdout: stdout, stderr: stderr)
    }

    private func waitFor(_ state: ServiceState, timeout: TimeInterval = 9) -> ServiceStatus {
        var status = currentStatus()
        let deadline = Date().addingTimeInterval(timeout)
        while status.state != state && Date() < deadline {
            usleep(300_000)
            status = currentStatus()
        }
        return status
    }

    private func extractPID(from output: String) -> String {
        guard let range = output.range(of: "pid = ") else { return "—" }
        var digits = ""
        var index = range.upperBound
        while index < output.endIndex {
            let character = output[index]
            guard character.isNumber else { break }
            digits.append(character)
            index = output.index(after: index)
        }
        return digits.isEmpty ? "—" : digits
    }

    // MARK: Log parsing

    private func loadLogTail() -> String {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: Config.logPath)) else { return "" }
        let maxBytes = 16 * 1024
        let slice = data.count > maxBytes ? data.suffix(maxBytes) : data
        return String(data: slice, encoding: .utf8) ?? ""
    }

    private func value(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        let rest = text[range.upperBound...]
        guard let newline = rest.firstIndex(where: { $0 == "\n" }) else { return nil }
        return String(rest[..<newline]).trimmingCharacters(in: .whitespaces)
    }

    private func pendingCode(in log: String) -> String? {
        let ns = log as NSString
        let waiting = ns.range(of: "Waiting for authorization", options: .backwards)
        guard waiting.location != NSNotFound else { return nil }
        var lastCompletion = -1
        for marker in ["Authorization successful", "Session restored", "Device ready"] {
            let location = ns.range(of: marker, options: .backwards).location
            if location != NSNotFound { lastCompletion = max(lastCompletion, Int(location)) }
        }
        guard lastCompletion < waiting.location else { return nil }
        guard let regex = try? NSRegularExpression(pattern: "[A-Z0-9]{4}-[A-Z0-9]{4}") else { return nil }
        let matches = regex.matches(in: log, range: NSRange(location: 0, length: ns.length))
        return matches.last.map { ns.substring(with: $0.range) }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - AppDelegate (UI)

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = ServiceController()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var status = ServiceStatus(state: .stopped, pid: "—")
    private var device = DeviceInfo()
    private var busy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        refresh()
        Timer.scheduledTimer(withTimeInterval: Config.refreshInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    private func refresh() {
        status = controller.currentStatus()
        device = controller.deviceInfo()
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        let running = status.state == .running

        let head = NSMenuItem(title: running ? "● Service is running" : "○ Service is stopped",
                              action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        let detail = NSMenuItem(title: "PID: \(status.pid)   Device: \(device.deviceName)",
                                action: nil, keyEquivalent: "")
        detail.isEnabled = false
        menu.addItem(detail)
        let userItem = NSMenuItem(title: "User: \(device.user)   \(onlineText())",
                                  action: nil, keyEquivalent: "")
        userItem.isEnabled = false
        menu.addItem(userItem)
        menu.addItem(.separator())

        let start = NSMenuItem(title: "▶ Start service", action: #selector(startTapped), keyEquivalent: "s")
        start.isEnabled = !busy
        menu.addItem(start)
        let stop = NSMenuItem(title: "■ Stop service", action: #selector(stopTapped), keyEquivalent: "x")
        stop.isEnabled = !busy
        menu.addItem(stop)
        let restart = NSMenuItem(title: "↻ Restart service", action: #selector(restartTapped), keyEquivalent: "r")
        restart.isEnabled = !busy
        menu.addItem(restart)
        if busy {
            let busyItem = NSMenuItem(title: "⏳ Working…", action: nil, keyEquivalent: "")
            busyItem.isEnabled = false
            menu.addItem(busyItem)
        }

        if let code = device.pendingPairingCode {
            menu.addItem(.separator())
            let pairing = NSMenuItem(title: "⚠️ Verify code: \(code)", action: #selector(openVerify), keyEquivalent: "")
            pairing.toolTip = "Click to open the verify page"
            menu.addItem(pairing)
            menu.addItem(NSMenuItem(title: "Copy verify code", action: #selector(copyPairingCode), keyEquivalent: ""))
        }

        menu.addItem(.separator())
        let logs = NSMenuItem(title: "Recent log", action: nil, keyEquivalent: "")
        let subMenu = NSMenu()
        for line in lastLogLines(12) {
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
            subMenu.addItem(item)
        }
        subMenu.addItem(.separator())
        subMenu.addItem(NSMenuItem(title: "Open log file…", action: #selector(openLogFile), keyEquivalent: ""))
        logs.submenu = subMenu
        menu.addItem(logs)
        menu.addItem(NSMenuItem(title: "Open Dashboard", action: #selector(openDashboard), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit RDC Control", action: #selector(quitApp), keyEquivalent: "q"))

        statusItem.menu = menu
        if let button = statusItem.button {
            button.setAccessibilityLabel("RDC Control")
            let title = NSMutableAttributedString(string: running ? "● RDC" : "○ RDC")
            let color: NSColor = running ? .systemGreen : .systemRed
            title.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: 1))
            title.addAttribute(.font, value: NSFont.systemFont(ofSize: 12, weight: .semibold),
                               range: NSRange(location: 0, length: title.length))
            button.attributedTitle = title
        }
    }

    private func onlineText() -> String {
        guard let online = device.isOnline else { return "" }
        return online ? "(device online)" : "(device offline)"
    }

    private func lastLogLines(_ count: Int) -> [String] {
        let data = (try? Data(contentsOf: URL(fileURLWithPath: Config.logPath))) ?? Data()
        guard !data.isEmpty else { return [] }
        let slice = data.count > 16 * 1024 ? data.suffix(16 * 1024) : data
        let text = String(data: slice, encoding: .utf8) ?? ""
        return Array(text.split(separator: "\n").map(String.init).suffix(count))
    }

    // MARK: Actions

    @objc private func startTapped() { run { try self.controller.start() } }
    @objc private func stopTapped() {
        let alert = NSAlert()
        alert.messageText = "Stop service?"
        alert.informativeText = "The device goes offline until you start it again (or log in again)."
        alert.addButton(withTitle: "Stop")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        run { try self.controller.stop() }
    }
    @objc private func restartTapped() { run { try self.controller.restart() } }

    @objc private func openVerify() { NSWorkspace.shared.open(Config.verifyURL) }
    @objc private func openDashboard() { NSWorkspace.shared.open(Config.dashboardURL) }
    @objc private func openLogFile() { NSWorkspace.shared.open(URL(fileURLWithPath: Config.logPath)) }

    @objc private func copyPairingCode() {
        guard let code = device.pendingPairingCode else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    private func run(_ action: @escaping () throws -> Void) {
        guard !busy else { return }
        busy = true
        refresh()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do { try action() } catch {
                DispatchQueue.main.async { self?.presentError(error) }
            }
            DispatchQueue.main.async {
                self?.busy = false
                self?.refresh()
            }
        }
    }

    private func presentError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "RDC Control"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
