import Foundation

@main
enum RuntimeContractSurfaceTests {
    static func main() {
        precondition(CommandRegistry.sourceCount == 282, "unexpected upstream command count")
        precondition(CommandRegistry.all.count == CommandRegistry.sourceCount, "registry count mismatch")

        precondition(!CommandRegistry.paletteCommands(supportedSetupCommands: nil, runtimeVersion: "1.0.10").contains { $0.title == "sandbox vault list" })
        precondition(CommandRegistry.paletteCommands(supportedSetupCommands: nil, runtimeVersion: "1.0.11").contains { $0.title == "sandbox vault list" })
        let titles = CommandRegistry.all.map(\.title)
        precondition(Set(titles).count == titles.count, "command titles must be unique")
        precondition(titles.contains("setup amp"), "Amp setup command is missing")
        precondition(titles.contains("setup kiro"), "Kiro setup command is missing")
        precondition(!titles.contains("setup omnigent") && !titles.contains("setup openhands"), "retired connector setup commands remain")
        precondition(titles.contains("setup galileo"), "Galileo setup command is missing")
        // `keys set` secret transport (runtime 1.0.0+ documents --value-stdin).
        let keysSetArgv = ["keys", "set", "OPENAI_API_KEY"]
        precondition(SecretStandardInputTransport.arguments(keysSetArgv, binary: "defenseclaw", standardInput: "s", runtimeVersion: "1.0.3")
                     == keysSetArgv + ["--value-stdin"], "runtime 1.0.3 must receive --value-stdin")
        precondition(SecretStandardInputTransport.arguments(keysSetArgv, binary: "defenseclaw", standardInput: "s", runtimeVersion: "0.8.10")
                     == keysSetArgv, "runtime 0.8.10 keeps the prompt-fallback transport")
        precondition(SecretStandardInputTransport.arguments(keysSetArgv, binary: "defenseclaw", standardInput: "s", runtimeVersion: nil)
                     == keysSetArgv, "an unknown runtime version must not add --value-stdin")
        precondition(SecretStandardInputTransport.arguments(keysSetArgv, binary: "defenseclaw", standardInput: nil, runtimeVersion: "1.0.3")
                     == keysSetArgv, "no stdin secret, no flag")
        precondition(SecretStandardInputTransport.arguments(keysSetArgv + ["--value-stdin"], binary: "defenseclaw", standardInput: "s", runtimeVersion: "1.0.3")
                     == keysSetArgv + ["--value-stdin"], "the flag is never appended twice")
        precondition(SecretStandardInputTransport.arguments(["keys", "list"], binary: "defenseclaw", standardInput: "s", runtimeVersion: "1.0.3")
                     == ["keys", "list"], "only keys set carries the flag")
        precondition(titles.contains("config show effective observability"), "effective observability command is missing")
        precondition(titles.contains("observability plan"), "observability plan command is missing")
        precondition(!titles.contains("setup observability migrate-splunk"), "retired migrate-splunk command remains")
        precondition(!titles.contains("setup redaction"), "retired setup redaction command remains")

        let bundledTitles = CommandRegistry.paletteCommands(supportedSetupCommands: []).map(\.title)
        precondition(!bundledTitles.contains("setup amp"), "runtime 0.8.10 must not expose setup amp")
        precondition(!bundledTitles.contains("setup kiro"), "runtimes without Kiro must not expose setup kiro")
        let unknownTitles = CommandRegistry.paletteCommands(supportedSetupCommands: nil).map(\.title)
        precondition(!unknownTitles.contains("setup kiro"), "unknown setup capability must fail closed")
        let futureTitles = CommandRegistry.paletteCommands(supportedSetupCommands: ["amp"]).map(\.title)
        precondition(!bundledTitles.contains("agent discovery runtime scan"), "unknown runtime capability must fail closed")
        let runtimeTitles = CommandRegistry.paletteCommands(
            supportedSetupCommands: [], supportedRuntimeCommands: ["scan"]
        ).map(\.title)
        precondition(runtimeTitles.contains("agent discovery runtime scan"), "supported Runtime scan is exposed")
        precondition(!runtimeTitles.contains("agent discovery runtime enable"), "each Runtime command is gated independently")
        precondition(futureTitles.contains("setup amp"), "runtimes reporting Amp may expose setup amp")
        precondition(!futureTitles.contains("setup kiro"), "Amp support must not imply Kiro support")
        let kiroTitles = CommandRegistry.paletteCommands(supportedSetupCommands: ["kiro"]).map(\.title)
        precondition(kiroTitles.contains("setup kiro"), "runtimes reporting Kiro may expose setup kiro")
        precondition(!kiroTitles.contains("setup amp"), "Kiro support must not imply Amp support")
        precondition(command(titled: "setup kiro").arguments == ["setup", "kiro", "--yes"])
        let setupCommands = CommandRegistry.setupCommands(from: """
        Usage: defenseclaw setup [OPTIONS] [COMMAND] [ARGS]...

        Commands:
          amp          Configure Amp.
          kiro         Configure Kiro.
          omnigent     Configure OmniGent.
                       Wrapped description text must not become a command.
        """)
        precondition(setupCommands == ["amp", "kiro", "omnigent"], "setup help capabilities must parse exactly")

        let galileo = command(titled: "setup galileo")
        precondition(galileo.requiresTerminal, "interactive Galileo setup must be terminal-only")

        let keysSet = command(titled: "keys set")
        precondition(keysSet.acceptsSecretInput, "keys set must use hidden stdin")
        let secret = "credential-value-that-must-not-enter-argv"
        let invocation = try! keysSet.invocation(
            extraArguments: ["GALILEO_API_KEY"],
            secretInput: secret
        )
        precondition(invocation.arguments == ["keys", "set", "GALILEO_API_KEY"])
        precondition(invocation.standardInput == secret)
        precondition(!invocation.arguments.contains(secret), "credential leaked into argv")

        let alertInvocation = try! command(titled: "alerts acknowledge").invocation(
            extraArguments: ["--severity", "HIGH"],
            secretInput: ""
        )
        precondition(alertInvocation.standardInput == AlertDispositionCommand.confirmationInput)
        precondition(alertInvocation.arguments == ["alerts", "acknowledge", "--severity", "HIGH"])

        let directAlertInvocation = AlertDispositionCommand.acknowledge(severity: "HIGH")
        precondition(directAlertInvocation.arguments == alertInvocation.arguments)
        precondition(directAlertInvocation.standardInput == "y")

        // Runtime 1.x: exactly the chosen alerts, as the TUI builds the
        // command (tui/panels/alerts.py::_alert_id_command_args).
        let first = "01a26c32-c0ff-7ee0-8000-000000000001"
        let second = "01a26c32-c0ff-7ee0-8000-000000000002-decision"
        let single = AlertDispositionCommand.exactInvocations(.acknowledge, ids: [first])
        precondition(single.rejected.isEmpty && single.invocations.count == 1)
        precondition(single.invocations[0].arguments == ["alerts", "acknowledge", "--id", first],
                     "one exact ID needs no --yes")
        precondition(single.invocations[0].standardInput == nil, "an exact-ID command types nothing on stdin")
        let pair = AlertDispositionCommand.exactInvocations(.dismiss, ids: [second, first, second])
        precondition(pair.invocations.map(\.arguments) == [["alerts", "dismiss", "--id", first, "--id", second, "--yes"]],
                     "IDs are unique and sorted, and several IDs confirm with --yes")
        precondition(!AlertDispositionCommand.suppliesConfirmation(for: pair.invocations[0].arguments)
                     && AlertDispositionCommand.suppliesConfirmation(for: directAlertInvocation.arguments),
                     "only the severity selector answers a prompt on stdin")

        // Nothing that is not a gateway alert ID reaches argv.
        for hostile in ["--severity", "-y", "", "gw:scan-1", "a b", "A1", "id;rm", "id\nx", "../x", "é1",
                        String(repeating: "a", count: 129)] {
            precondition(!AlertDispositionCommand.isValidAlertID(hostile), "rejected alert ID: \(hostile.debugDescription)")
        }
        for valid in [first, second, "a", "0", "abc_def.ghi-1", String(repeating: "a", count: 128)] {
            precondition(AlertDispositionCommand.isValidAlertID(valid), "accepted alert ID: \(valid)")
        }
        let mixed = AlertDispositionCommand.exactInvocations(.acknowledge, ids: [first, "--yes", "gw:scan-1"])
        precondition(mixed.rejected == ["--yes", "gw:scan-1"] && mixed.invocations.count == 1
                     && mixed.invocations[0].arguments == ["alerts", "acknowledge", "--id", first],
                     "invalid IDs are reported and left out of argv")
        precondition(AlertDispositionCommand.exactInvocations(.dismiss, ids: ["--id"]).invocations.isEmpty,
                     "no valid ID means no command")

        // Batches stay under the gateway's selector cap (1,000 IDs).
        let many = (0..<1_203).map { String(format: "alert-%05d", $0) }
        let batches = AlertDispositionCommand.exactInvocations(.dismiss, ids: many)
        let batchSizes = batches.invocations.map { $0.arguments.filter { $0 == "--id" }.count }
        precondition(batchSizes == [500, 500, 203], "batches of at most 500 IDs: \(batchSizes)")
        precondition(batches.invocations.allSatisfy { $0.arguments.last == "--yes" && $0.arguments.count <= 2 + 2 * 500 + 1 })
        precondition(AlertDispositionCommand.maximumIDsPerInvocation <= 1_000)
        let small = AlertDispositionCommand.exactInvocations(.acknowledge, ids: many, batchSize: 5_000)
        precondition(small.invocations.count == 3, "a caller cannot raise the batch size past the cap")
        let lastOfOne = AlertDispositionCommand.exactInvocations(.acknowledge, ids: Array(many.prefix(501)))
        precondition(lastOfOne.invocations.count == 2 && lastOfOne.invocations[1].arguments == ["alerts", "acknowledge", "--id", many[500]],
                     "a final batch of one ID carries no --yes")

        precondition(AlertDispositionCommand.supportsExactIDs(runtimeVersion: "1.0.13")
                     && AlertDispositionCommand.supportsExactIDs(runtimeVersion: " 2.1.0 ")
                     && !AlertDispositionCommand.supportsExactIDs(runtimeVersion: "0.8.9")
                     && !AlertDispositionCommand.supportsExactIDs(runtimeVersion: nil)
                     && !AlertDispositionCommand.supportsExactIDs(runtimeVersion: "unknown"),
                     "exact IDs are a 1.x CLI feature")

        print("Runtime contract surface tests passed")
    }

    private static func command(titled title: String) -> CommandDefinition {
        guard let result = CommandRegistry.all.first(where: { $0.title == title }) else {
            preconditionFailure("missing command: \(title)")
        }
        return result
    }
}
