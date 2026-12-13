import Foundation

@main
enum AIDiscoveryActionPolicyTests {
    static func main() {
        let disabled = AIDiscoveryPrimaryAction.resolve(enabled: false)
        expect(disabled == .enable, "disabled discovery must offer Enable")
        expect(disabled.label == "Enable AI Discovery", "enable action label drifted")
        expect(
            disabled.arguments == ["agent", "discovery", "enable", "--yes"],
            "enable action must use the canonical non-interactive runtime command"
        )

        let enabled = AIDiscoveryPrimaryAction.resolve(enabled: true)
        expect(enabled == .scan, "enabled discovery must offer Scan")
        expect(enabled.label == "Scan Now", "scan action label drifted")
        expect(
            enabled.arguments == ["agent", "discovery", "scan"],
            "scan action must use the canonical runtime command"
        )

        // app._sync_ai_discovery_controls: on in config, not started by the
        // running gateway, so the same command only restarts it.
        expect(disabled.label(restartPending: true) == "Apply (Restart Gateway)", "restart-pending enable says what it does")
        expect(disabled.label(restartPending: false) == "Enable AI Discovery" && enabled.label(restartPending: true) == "Scan Now",
               "only a pending Enable is relabelled")
        var pending = AIUsageSnapshot()
        pending.enabled = false
        pending.configuredEnabled = true
        expect(pending.restartPending, "config on with the gateway off is restart pending")
        pending.enabled = true
        expect(!pending.restartPending, "a running service is not pending")
        pending.enabled = false
        pending.configuredEnabled = nil
        expect(!pending.restartPending, "an older gateway that does not report config is not pending")

        // The TUI's `d` / Disable button and `e` / Export.
        expect(AIDiscoveryPrimaryAction.disable.arguments == ["agent", "discovery", "disable", "--yes"],
               "disable uses the canonical non-interactive runtime command")
        expect(AIDiscoveryPrimaryAction.disable.category == "setup" && AIDiscoveryPrimaryAction.resolve(enabled: true) != .disable,
               "disable is never the one-click primary action")
        expect(AIDiscoveryPrimaryAction.disableConsequence.contains("restarts the gateway"), "the confirmation names the restart")
        expect(AIDiscoveryPrimaryAction.exportArguments == ["agent", "usage", "--json"], "export reads the sidecar snapshot read-only")
        expect(AIDiscoveryPrimaryAction.exportFileName(at: Date(timeIntervalSince1970: 1_797_077_472))
                == "defenseclaw-ai-usage-20261212T121112Z.json", "export file name carries a UTC stamp: \(AIDiscoveryPrimaryAction.exportFileName(at: Date(timeIntervalSince1970: 1_797_077_472)))")

        expect(
            AIDiscoveryScanRequestStep.resolve(statusLoaded: false, enabled: false) == .loadStatus,
            "a first-open scan request must wait for status instead of being dropped"
        )
        expect(
            AIDiscoveryScanRequestStep.resolve(statusLoaded: true, enabled: false) == .showDisabled,
            "a disabled status must explain how to enable discovery"
        )
        expect(
            AIDiscoveryScanRequestStep.resolve(statusLoaded: true, enabled: true) == .scan,
            "an enabled status must run the requested scan"
        )

        let disabledBody = #"{"error":"ai discovery disabled"}"#
        expect(
            GatewayErrorBody.userFacingMessage(status: 503, body: disabledBody)
                == "AI Discovery is disabled. Enable it before starting a scan.",
            "canonical disabled response must be actionable"
        )
        expect(
            GatewayErrorBody.userFacingMessage(status: 500, body: disabledBody) == nil,
            "non-503 responses must retain their normal error handling"
        )
        expect(
            GatewayErrorBody.userFacingMessage(status: 503, body: #"{"error":"internal details"}"#) == nil,
            "unknown gateway bodies must not be surfaced"
        )

        print("AI Discovery action policy tests passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("FAILED: \(message)\n", stderr)
            exit(1)
        }
    }
}
