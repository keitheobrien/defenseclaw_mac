import Foundation

enum AIDiscoveryPrimaryAction: Equatable, Sendable {
    case enable
    case scan
    /// The TUI's `d` while discovery is on (app._handle_ai_discovery_control
    /// "ai-disable"). Never the primary action: it is offered beside Scan and
    /// confirmed first.
    case disable

    static func resolve(enabled: Bool) -> Self {
        enabled ? .scan : .enable
    }

    var title: String {
        switch self {
        case .enable: "Enable AI Discovery"
        case .scan: "Scan AI Discovery"
        case .disable: "Disable AI Discovery"
        }
    }

    var label: String {
        switch self {
        case .enable: "Enable AI Discovery"
        case .scan: "Scan Now"
        case .disable: "Disable AI Discovery"
        }
    }

    /// On in config but the running gateway has not started it: the same
    /// command restarts the gateway, so the button says that
    /// (app._sync_ai_discovery_controls "Apply (restart gateway)").
    func label(restartPending: Bool) -> String {
        self == .enable && restartPending ? "Apply (Restart Gateway)" : label
    }

    func help(restartPending: Bool) -> String {
        self == .enable && restartPending
            ? "Restart the gateway so AI discovery starts: defenseclaw agent discovery enable --yes"
            : label
    }

    var systemImage: String {
        switch self {
        case .enable: "power"
        case .scan: "wand.and.rays"
        case .disable: "poweroff"
        }
    }

    var arguments: [String] {
        switch self {
        case .enable: ["agent", "discovery", "enable", "--yes"]
        case .scan: ["agent", "discovery", "scan"]
        case .disable: ["agent", "discovery", "disable", "--yes"]
        }
    }

    var category: String {
        switch self {
        case .enable, .disable: "setup"
        case .scan: "scan"
        }
    }

    var successEffects: [String] {
        switch self {
        case .enable: ["AI Discovery enabled", "Initial AI usage scan completed"]
        case .scan: ["AI Discovery snapshot refreshed"]
        case .disable: ["AI Discovery disabled", "Gateway restarted to stop the discovery service"]
        }
    }

    /// What Disable changes, in the CLI's words (`agent discovery disable`).
    static let disableConsequence = "Disables the sidecar AI discovery service and its runtime planes: sets "
        + "ai_discovery.enabled and ai_discovery.runtime.enabled to false in config.yaml (the selected planes are "
        + "kept for the next enable) and restarts the gateway so the discovery service stops."

    /// The read-only command behind Export JSON: the same AI usage snapshot
    /// the panel shows, from the running sidecar
    /// (app._export_ai_discovery_snapshot exports the loaded snapshot).
    static let exportArguments = ["agent", "usage", "--json"]

    /// `defenseclaw-ai-usage-<UTC stamp>.json`, the TUI's export file name.
    static func exportFileName(at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return "defenseclaw-ai-usage-\(formatter.string(from: date)).json"
    }
}

enum AIDiscoveryScanRequestStep: Equatable, Sendable {
    case loadStatus
    case showDisabled
    case scan

    static func resolve(statusLoaded: Bool, enabled: Bool) -> Self {
        guard statusLoaded else { return .loadStatus }
        return enabled ? .scan : .showDisabled
    }
}
