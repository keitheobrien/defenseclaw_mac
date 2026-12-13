import Foundation

struct AlertDispositionInvocation: Equatable, Sendable {
    let arguments: [String]
    /// Answer for the CLI's own confirmation prompt; nil when the argv
    /// already carries the confirmation (`--yes`) or needs none.
    let standardInput: String?
}

enum AlertDispositionCommand {
    enum Disposition: String, Sendable {
        case acknowledge
        case dismiss
    }

    /// Runtime 0.8.9 keeps severity selectors and asks for confirmation before
    /// applying a broad mutation. Supplying the answer on stdin also remains
    /// compatible with older tagged runtimes that ignore it.
    static let confirmationInput = "y"

    /// One `alerts acknowledge|dismiss` invocation carries at most this many
    /// `--id` selectors: the most the TUI ever sends at once (its 500-row
    /// alert window, tui/panels/alerts.py::_alert_id_command_args) and half
    /// the gateway's own cap (internal/gateway/alert_acknowledgement_v8.go
    /// maxAlertSelectorIDs = 1000, 64 KiB request body).
    static let maximumIDsPerInvocation = 500

    static func acknowledge(severity: String) -> AlertDispositionInvocation {
        invocation(action: "acknowledge", severity: severity)
    }

    static func dismiss(severity: String?) -> AlertDispositionInvocation {
        invocation(action: "dismiss", severity: severity ?? "all")
    }

    static func suppliesConfirmation(for arguments: [String]) -> Bool {
        // An exact-ID invocation confirms itself with --yes (or needs no
        // confirmation for one ID), so nothing is typed on its stdin.
        guard !arguments.contains("--id") else { return false }
        return arguments.starts(with: ["alerts", "acknowledge"])
            || arguments.starts(with: ["alerts", "dismiss"])
    }

    /// `alerts acknowledge|dismiss --id` exists on the 1.x CLI
    /// (cli/defenseclaw/commands/cmd_alerts.py::alerts_acknowledge); older
    /// tagged runtimes only select by severity.
    static func supportsExactIDs(runtimeVersion: String?) -> Bool {
        guard let version = runtimeVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              let major = version.split(separator: ".").first.flatMap({ Int($0) })
        else { return false }
        return major >= 1
    }

    /// The gateway's alert-ID rule (normalizeAlertAcknowledgementV8Selector →
    /// observability.IsStableToken): lower-case ASCII letters, digits, dot,
    /// underscore or hyphen, starting with a letter or digit, at most 128
    /// bytes. Anything else never reaches argv; a leading "-" in particular
    /// could otherwise be read as an option.
    static func isValidAlertID(_ id: String) -> Bool {
        let scalars = Array(id.unicodeScalars)
        guard !scalars.isEmpty, scalars.count <= 128 else { return false }
        func isLowerAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
            (scalar.value >= 0x61 && scalar.value <= 0x7A) || (scalar.value >= 0x30 && scalar.value <= 0x39)
        }
        guard isLowerAlphanumeric(scalars[0]) else { return false }
        return scalars.allSatisfy { scalar in
            isLowerAlphanumeric(scalar) || scalar == "." || scalar == "_" || scalar == "-"
        }
    }

    /// The exact-ID invocations for `ids`, as the TUI builds them
    /// (tui/panels/alerts.py::_alert_id_command_args): sorted unique IDs, one
    /// `--id` each, and `--yes` only when an invocation names more than one
    /// (the CLI confirms a single exact ID without a prompt). IDs that fail
    /// `isValidAlertID` are returned in `rejected` and never appear in argv.
    static func exactInvocations(
        _ disposition: Disposition,
        ids: [String],
        batchSize: Int = maximumIDsPerInvocation
    ) -> (invocations: [AlertDispositionInvocation], rejected: [String]) {
        let unique = Array(Set(ids)).sorted()
        let valid = unique.filter(isValidAlertID)
        let rejected = unique.filter { !isValidAlertID($0) }
        let size = max(1, min(batchSize, maximumIDsPerInvocation))
        var invocations: [AlertDispositionInvocation] = []
        var start = 0
        while start < valid.count {
            let batch = valid[start..<min(start + size, valid.count)]
            var arguments = ["alerts", disposition.rawValue]
            for id in batch { arguments.append(contentsOf: ["--id", id]) }
            if batch.count > 1 { arguments.append("--yes") }
            invocations.append(AlertDispositionInvocation(arguments: arguments, standardInput: nil))
            start += size
        }
        return (invocations, rejected)
    }

    private static func invocation(action: String, severity: String) -> AlertDispositionInvocation {
        AlertDispositionInvocation(
            arguments: ["alerts", action, "--severity", severity],
            standardInput: confirmationInput
        )
    }
}
