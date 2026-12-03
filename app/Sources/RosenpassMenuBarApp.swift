import SwiftUI
import AppKit

let agentLabel = "com.rosenpass.macos.agent"
let statusPath = "/usr/local/var/rosenpass-macos/status"
let logPath = "/var/log/rosenpass-macos.log"
let wgPath = "/opt/homebrew/bin/wg"
let launchctlPath = "/bin/launchctl"
let osascriptPath = "/usr/bin/osascript"

@main
struct RosenpassMenuBarApp: App {
    @StateObject private var model = AgentModel()

    var body: some Scene {
        MenuBarExtra("Rosenpass", systemImage: model.iconName) {
            AgentPanel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Written by the root agent after every successful key exchange. Contains a
/// fingerprint of the PSK, never the key itself.
struct AgentStatus: Decodable {
    let lastExchange: TimeInterval
    let pskFingerprint: String
    let endpoint: String

    var age: TimeInterval { Date().timeIntervalSince1970 - lastExchange }
    var isFresh: Bool { age >= 0 && age < 300 }
}

enum AgentState {
    case running(AgentStatus)
    case stale(AgentStatus)
    case loaded
    case stopped
}

final class AgentModel: ObservableObject {
    @Published var state: AgentState = .stopped
    @Published var lastError: String?

    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    var iconName: String {
        switch state {
        case .running: return "lock.shield.fill"
        case .stale, .loaded: return "lock.shield"
        case .stopped: return "lock.slash"
        }
    }

    var headline: String {
        switch state {
        case .running: return "Post-quantum link active"
        case .stale: return "Key exchange has stopped"
        case .loaded: return "Waiting for first key exchange"
        case .stopped: return "Agent stopped"
        }
    }

    var detail: String {
        switch state {
        case .running(let status):
            return "PSK rotated \(Self.format(age: status.age)) ago · \(status.pskFingerprint)"
        case .stale(let status):
            return "Last rotation \(Self.format(age: status.age)) ago · \(status.pskFingerprint)"
        case .loaded:
            return "The agent is running but has not completed an exchange yet."
        case .stopped:
            return "No tunnel. Traffic is not being protected."
        }
    }

    var isHealthy: Bool {
        if case .running = state { return true }
        return false
    }

    var isStopped: Bool {
        if case .stopped = state { return true }
        return false
    }

    func refresh() {
        if let status = readStatus() {
            state = status.isFresh ? .running(status) : .stale(status)
            return
        }
        state = isAgentLoaded() ? .loaded : .stopped
    }

    func start() {
        runAsAdmin("\(launchctlPath) kickstart -k system/\(agentLabel)", action: "start")
    }

    func stop() {
        runAsAdmin("\(launchctlPath) bootout system/\(agentLabel)", action: "stop")
    }

    func copyDiagnostics() {
        let command = """
        echo "== agent =="; \(launchctlPath) print system/\(agentLabel) 2>&1 | head -20; \
        echo; echo "== status =="; cat \(statusPath) 2>&1; \
        echo; echo "== psk fingerprints =="; \(wgPath) show all preshared-keys 2>&1; \
        echo; echo "== tunnels =="; \(wgPath) show all 2>&1; \
        echo; echo "== log =="; tail -40 \(logPath) 2>&1
        """
        runAsAdmin(command, action: "collect diagnostics") { [weak self] output in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(output, forType: .string)
            self?.lastError = nil
        }
    }

    func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: logPath))
    }

    // MARK: - status

    private func readStatus() -> AgentStatus? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: statusPath)),
              let status = try? JSONDecoder().decode(AgentStatus.self, from: data) else {
            return nil
        }
        return status
    }

    private func isAgentLoaded() -> Bool {
        run(launchctlPath, ["print", "system/\(agentLabel)"]).status == 0
    }

    static func format(age: TimeInterval) -> String {
        let seconds = max(0, Int(age.rounded()))
        if seconds < 90 { return "\(seconds)s" }
        if seconds < 5400 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h"
    }

    // MARK: - process helpers

    private struct Result {
        let status: Int32
        let output: String
    }

    @discardableResult
    private func run(_ path: String, _ args: [String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return Result(status: -1, output: error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus,
                      output: String(data: data, encoding: .utf8) ?? "")
    }

    /// `do shell script ... with administrator privileges` is the only way to
    /// act on a root LaunchDaemon without shipping a privileged helper.
    private func runAsAdmin(_ command: String, action: String,
                            completion: ((String) -> Void)? = nil) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.run(osascriptPath, ["-e", script])
            DispatchQueue.main.async {
                if result.status == 0 {
                    self.lastError = nil
                    if let completion { completion(result.output) }
                    self.refresh()
                } else if !result.output.contains("-128") { // user cancelled
                    self.lastError = "\(action) failed: \(result.output)"
                }
            }
        }
    }
}

struct AgentPanel: View {
    @ObservedObject var model: AgentModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.isHealthy ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(model.headline)
                    .font(.headline)
            }

            Text(model.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Divider()

            HStack {
                Button("Start") { model.start() }
                    .disabled(!model.isStopped)
                Button("Stop") { model.stop() }
                    .disabled(model.isStopped)
                Spacer()
                Button("Copy diagnostics") { model.copyDiagnostics() }
            }

            if let error = model.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            Divider()

            HStack {
                Button("Open log") { model.openLog() }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(12)
        .frame(width: 380)
    }
}
