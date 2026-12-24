// Disposable native host for the production views. The runner supplies only a
// synthetic installation and replaces @main in a temporary source copy.
import AppKit
import SwiftUI

private final class FixtureReleaseProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "api.github.com" && url.path.contains(UpdateChecker.repo))
        let fixture = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEFENSECLAW_HOME"]!)
        let version = try! String(contentsOf: fixture.appendingPathComponent("app-version"), encoding: .utf8)
        let reply = HTTPURLResponse(url: url, statusCode: version.isEmpty ? 503 : 200, httpVersion: nil, headerFields: nil)!
        let name = "DefenseClawMac-\(version).zip"
        let asset = ["name": name, "digest": "sha256:" + String(repeating: "a", count: 64),
                     "browser_download_url": "https://example.invalid/" + name]
        let body = try! JSONSerialization.data(withJSONObject: ["tag_name": "v" + version, "assets": [asset]])
        client!.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: body)
        client!.urlProtocolDidFinishLoading(self)
    }
}

@main
struct PanelNativeSmokeTests {
    @MainActor static func main() {
        CLIProcessGroupLauncher.execIfRequested()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if ProcessInfo.processInfo.environment["PARITY_UPGRADE_ONLY"] == "1" {
            precondition(FileManager.default.homeDirectoryForCurrentUser.path == ProcessInfo.processInfo.environment["HOME"], "upgrade test must use only the disposable home")
        }
        let updaterOnly = ProcessInfo.processInfo.environment["PARITY_UPDATER_ONLY"] == "1"
        let config = URLSessionConfiguration.ephemeral
        if updaterOnly { config.protocolClasses = [FixtureReleaseProtocol.self] }
        let state = AppState(updater: UpdateChecker(session: URLSession(configuration: config)), gatewayListenerTrust: { _ in true }, runtimeUpgradeAgents: {
            guard let home = ProcessInfo.processInfo.environment["DEFENSECLAW_HOME"] else { return [] }
            let fixture = URL(fileURLWithPath: home)
            guard FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-running").path) else { return [] }
            return [.init(kind: .openCode, pid: 92506, executable: fixture.appendingPathComponent("bin/opencode").path)]
        })
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1180, height: 800),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PARITY_SCREENSHOTS"]!)
        try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        func tables(_ view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        func accessibilityNodes(_ root: NSObject) -> [NSObject] {
            var seen = Set<ObjectIdentifier>()
            func visit(_ node: NSObject, depth: Int) -> [NSObject] {
                guard depth < 20, seen.count < 5000, seen.insert(ObjectIdentifier(node)).inserted else { return [] }
                let children = node.accessibilityAttributeValue(.children) as? [NSObject] ?? []
                return [node] + children.flatMap { visit($0, depth: depth + 1) }
            }
            return visit(root, depth: 0)
        }
        func capture(_ name: String, _ host: NSView) {
            let destination = output.appendingPathComponent(name + ".png")
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), destination.path]
            do {
                try shot.run()
                shot.waitUntilExit()
                if shot.terminationStatus == 0 { return }
            } catch { }
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("No bitmap") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: destination)
            print("NOTE bitmap fallback for \(name): window capture unavailable")
        }
        func show(_ name: String, _ view: AnyView) async {
            let content = name.hasPrefix("inspection-")
                ? AnyView(ScrollView { view.frame(maxWidth: .infinity, alignment: .leading).padding(12) }) : view
            let host = NSHostingView(rootView: content.environment(state).background(Color(nsColor: .windowBackgroundColor)))
            window.contentView = host
            if PanelID(rawValue: name) != nil {
                window.setContentSize(NSSize(width: 1180, height: 800))
            }
            window.title = "Parity fixture: " + name
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(2))
            if name.hasPrefix("opencode-") {
                func scrollViews(_ view: NSView) -> [NSScrollView] {
                    (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
                }
                for scroll in scrollViews(host) {
                    if let document = scroll.documentView {
                        document.scroll(NSPoint(x: 0, y: max(0, document.bounds.height - scroll.contentView.bounds.height)))
                        scroll.reflectScrolledClipView(scroll.contentView)
                    }
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
            capture(name, host)
            let nativeTables = tables(host)
            if name == "palette" {
                let commands = CommandRegistry.paletteCommands(supportedSetupCommands: state.runtimeSetupCommands,
                                                               supportedRuntimeCommands: state.runtimeDiscoveryCommands,
                                                               runtimeVersion: state.installedRuntimeVersion,
                                                               rootCommands: state.runtimeRootCommands)
                let index = commands.firstIndex { $0.arguments == ["version"] }!
                let table = nativeTables.first!
                // The first palette row is the free-form command editor.
                table.scrollRowToVisible(index + 1)
                try? await Task.sleep(for: .milliseconds(250))
                table.selectRowIndexes(IndexSet(integer: index + 1), byExtendingSelection: false)
                try? await Task.sleep(for: .milliseconds(500))
                let button = accessibilityNodes(host).first {
                    ($0.accessibilityAttributeValue(.role) as? String) == "AXButton"
                        && ($0.accessibilityAttributeValue(.identifier) as? String) == "palette-run-version"
                }
                precondition(table.selectedRow == index + 1, "select the version command")
                let priorIDs = Set(state.activity.entries.map(\.id))
                if let button {
                    button.accessibilityPerformAction(.press)
                } else {
                    // Some macOS versions omit the split view's detail pane
                    // from the in-process AX tree. Use Run's Return shortcut.
                    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil,
                                                characters: "\r", charactersIgnoringModifiers: "\r",
                                                isARepeat: false, keyCode: 36)!
                    precondition(window.performKeyEquivalent(with: event), "palette default action must be reachable")
                }
                try? await Task.sleep(for: .seconds(2))
                capture("palette-version", host)
                precondition(state.activity.entries.contains {
                    !priorIDs.contains($0.id) && $0.title == "version" && $0.status == .succeeded
                }, "palette version action must reach Activity")
                print("PASS palette version executed via \(button == nil ? "Return" : "AX") and recorded in Activity")
            }
            for table in nativeTables where table.numberOfRows > 0 {
                window.makeFirstResponder(table)
                table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                try? await Task.sleep(for: .milliseconds(350))
                window.setContentSize(NSSize(width: 980, height: 760))
                try? await Task.sleep(for: .milliseconds(350))
                capture(name + "-detail", host)
                table.deselectAll(nil)
            }
            window.setContentSize(NSSize(width: 1180, height: 800))
            print("PASS render \(name); tables=\(nativeTables.count); rows=\(nativeTables.map(\.numberOfRows))")
            fflush(stdout)
        }
        Task { @MainActor in
            if updaterOnly {
                let fixture = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEFENSECLAW_HOME"]!)
                @MainActor func check(_ version: String) async {
                    try! Data(version.utf8).write(to: fixture.appendingPathComponent("app-version"))
                    await state.checkForMacAppUpdate(force: true)
                    precondition(state.upgradeState == .idle && state.activity.entries.isEmpty)
                }
                state.selectedSettingsTab = .general
                await check(UpdateChecker.currentVersion)
                precondition(state.availableUpdate == nil && state.publishedAppVersion == UpdateChecker.currentVersion)
                await show("updater-current", AnyView(AppSettingsView()))
                await check("")
                precondition(state.appUpdateCheckFailed)
                await show("updater-failed", AnyView(AppSettingsView()))
                await check("1.1.45")
                precondition(!state.appUpdateCheckFailed && state.availableUpdate?.version == "1.1.45")
                state.updateBannerDismissed = true
                await check("1.1.45")
                precondition(!state.updateBannerDismissed)
                await show("updater-available", AnyView(AppSettingsView()))
                print("PASS all native panel/form renders completed")
                fflush(stdout)
                app.terminate(nil)
                return
            }
            await state.pulse()
            await state.pulse()
            let version = await state.runCommand(title: "Fixture version check", arguments: ["--version"],
                                                 mutation: false, category: "diagnostics", origin: "Parity fixture")
            precondition(version.succeeded && version.output.contains("1.0.0"))
            precondition(!state.activity.entries.isEmpty, "CLI command must be recorded in Activity")
            if ProcessInfo.processInfo.environment["PARITY_RUNTIME1010_ONLY"] == "1" {
                let fixture = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEFENSECLAW_HOME"]!)
                state.installedRuntimeVersion = "1.0.9"
                await show("runtime1010-older-runtime", AnyView(RuntimeFeaturesView(area: .routing)))
                state.installedRuntimeVersion = "1.0.10"
                await show("runtime1010-routing", AnyView(RuntimeFeaturesView(area: .routing)))
                precondition(state.activity.entries.contains { $0.title == "Read routing routing" && $0.output.contains("fast") })
                await show("runtime1010-usage", AnyView(RuntimeFeaturesView(area: .routing, initialTab: "Usage")))
                precondition(state.activity.entries.contains { $0.title == "Read routing usage" && $0.output.contains("price unavailable") })
                await show("runtime1010-prices", AnyView(RuntimeFeaturesView(area: .routing, initialTab: "Prices")))
                await show("runtime1010-substrate", AnyView(RuntimeFeaturesView(area: .substrate)))
                await show("runtime1010-controls", AnyView(RuntimeFeaturesView(area: .controls)))
                await show("runtime1010-context", AnyView(RuntimeFeatureActionSheet(action: Runtime1010Features.context)))
                await show("runtime1010-alignment", AnyView(RuntimeFeatureActionSheet(action: Runtime1010Features.alignment)))
                await show("runtime1010-setup", AnyView(SetupView()))
                let action = Runtime1010Features.routing.first { $0.id == "model-add" }!
                await show("runtime1010-add-model", AnyView(RuntimeFeatureActionSheet(action: action, initialValues: ["name": "native-fixture", "provider": "openai", "model": "fixture-model"])))
                @MainActor func press(_ title: String) async {
                    let marker = title == "Review" ? "runtime1010-review" : "runtime1010-apply"
                    try! Data().write(to: fixture.appendingPathComponent(marker + "-ready"))
                    for _ in 0..<200 {
                        if FileManager.default.fileExists(atPath: fixture.appendingPathComponent(marker + "-done").path) { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    precondition(FileManager.default.fileExists(atPath: fixture.appendingPathComponent(marker + "-done").path), "External UI driver must press \(title)")
                    try? await Task.sleep(for: .seconds(2))
                }
                await press("Review")
                capture("runtime1010-review-model", window.contentView!)
                await press("Apply Change")
                precondition(state.activity.entries.contains { $0.title == "Add model" && $0.output.contains("Fixture routing command applied") }, "native Apply must record the command in Activity")
                capture("runtime1010-applied-model", window.contentView!)
                for marker in ["routing-managed", "routing-fail", "routing-malformed"] {
                    try! Data().write(to: fixture.appendingPathComponent(marker))
                    await show("runtime1010-" + marker, AnyView(RuntimeFeaturesView(area: .routing)))
                    try! FileManager.default.removeItem(at: fixture.appendingPathComponent(marker))
                }
                await show("runtime1010-activity", AnyView(ActivityView()))
                print("PASS runtime 1.0.10 native routing, usage, prices, Substrate, review/apply, managed and failure states")
                print("PASS all native panel/form renders completed")
                fflush(stdout)
                app.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["PARITY_UPGRADE_ONLY"] == "1" {
                let fixture = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEFENSECLAW_HOME"]!)
                let versionFile = fixture.appendingPathComponent("runtime-version")
                let sourceMarker = fixture.appendingPathComponent(".local/bin/.defenseclaw-source-root")
                try! FileManager.default.createDirectory(at: sourceMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
                var launchArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
                launchArguments.removeValue(forKey: CLIRunner.pathOverrideKey)
                UserDefaults.standard.setVolatileDomain(launchArguments, forName: UserDefaults.argumentDomain)
                let scenarios = ProcessInfo.processInfo.environment["PARITY_OPENCODE_ONLY"] == "1" ? [] : ["success", "failure", "cancelled", "unverified", "equal", "newer", "source", "source-switch", "source-failure", "source-launcher", "source-stale-consent"]
                for scenario in scenarios {
                    UserDefaults.standard.set(fixture.appendingPathComponent("bin/defenseclaw").path, forKey: CLIRunner.pathOverrideKey)
                    await state.cli.invalidateBinaryCache()
                    let switching = scenario.hasPrefix("source-")
                    var sourceBytes: Data?
                    let checkout = fixture.appendingPathComponent("checkout")
                    let sourceCLI = checkout.appendingPathComponent(".venv/bin/defenseclaw")
                    if switching {
                        try! FileManager.default.createDirectory(at: sourceCLI.deletingLastPathComponent(), withIntermediateDirectories: true)
                        let mock = try! String(contentsOf: fixture.appendingPathComponent("bin/defenseclaw"), encoding: .utf8)
                        let encodedRoot = String(data: try! JSONSerialization.data(withJSONObject: fixture.path, options: [.fragmentsAllowed, .withoutEscapingSlashes]), encoding: .utf8)!
                        sourceBytes = Data(mock.replacingOccurrences(of: "root = Path(__file__).resolve().parent.parent", with: "root = Path(\(encodedRoot))", range: mock.range(of: "root = Path(__file__).resolve().parent.parent")).utf8)
                        try! sourceBytes!.write(to: sourceCLI)
                        try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sourceCLI.path)
                        let markerData = try! JSONSerialization.data(withJSONObject: ["schema_version": 2, "checkout_root": checkout.path])
                        try! markerData.write(to: sourceMarker)
                        try! FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sourceMarker.path)
                        let launcher = fixture.appendingPathComponent(".local/bin/defenseclaw")
                        try? FileManager.default.removeItem(at: launcher)
                        try! FileManager.default.createSymbolicLink(at: launcher, withDestinationURL: sourceCLI)
                        UserDefaults.standard.set(sourceCLI.path, forKey: CLIRunner.pathOverrideKey)
                        try! Data().write(to: fixture.appendingPathComponent("source-switch-fixture"))
                    }
                    try! Data((scenario == "equal" ? "1.0.1" : scenario == "newer" ? "1.0.2" : "1.0.0").utf8).write(to: versionFile)
                    if ["failure", "source-failure"].contains(scenario) { try! Data().write(to: fixture.appendingPathComponent("fail-upgrade")) }
                    if scenario == "unverified" { try! Data().write(to: fixture.appendingPathComponent("unchanged-upgrade")) }
                    if scenario == "source" { try! Data("fixture source".utf8).write(to: sourceMarker) }
                    if scenario == "source-launcher" { try! Data().write(to: fixture.appendingPathComponent("unchanged-launcher")) }
                    state.runtimeUpgradeState = .idle
                    await state.refreshInstalledRuntimeVersion()
                    state.availableRuntimeUpdate = ReleaseInfo(tag: "1.0.1", version: "1.0.1", assetName: "", assetURL: "", assetSHA256: "", htmlURL: "https://example.invalid/release", notes: "Fixture")
                    state.publishedRuntimeVersion = "1.0.1"
                    state.runtimeReleaseChecked = true
                    state.selectedSettingsTab = .general
                    if scenario == "success" { await show("runtime-upgrade-ready", AnyView(AppSettingsView())) }
                    let priorIDs = Set(state.activity.entries.map(\.id))
                    var sourceRequest: AppState.SourceRuntimeSwitchRequest?
                    if switching {
                        guard let request = state.sourceRuntimeSwitchRequest else {
                            fatalError("valid source switch must be offered")
                        }
                        if scenario == "source-switch" { await show("source-runtime-switch-ready", AnyView(AppSettingsView())) }
                        if scenario == "source-stale-consent" {
                            state.availableRuntimeUpdate = ReleaseInfo(tag: "1.0.2", version: "1.0.2", assetName: "", assetURL: "", assetSHA256: "", htmlURL: "https://example.invalid", notes: "")
                        }
                        sourceRequest = request
                        state.performSourceRuntimeSwitch(request)
                    } else { state.performRuntimeUpgrade() }
                    var streamed = false
                    for _ in 0..<200 {
                        try? await Task.sleep(for: .milliseconds(100))
                        if state.runtimeUpgradeOutput.contains("Fixture runtime upgrade in progress"),
                           let currentID = state.runtimeUpgradeRunID,
                           state.activity.entries.contains(where: { $0.id == currentID && $0.status.isActive }) {
                            if !streamed && scenario == "success", let host = window.contentView { capture("runtime-upgrade-progress", host) }
                            await state.refreshInstalledRuntimeVersion()
                            precondition(state.installedRuntimeVersion == "1.0.0", "background checks must not clear the installed version mid-upgrade")
                            let auditAvailable = await state.audit.isAvailable
                            precondition(!auditAvailable, "audit reader must be suspended during replacement")
                            if !streamed, scenario == "cancelled", let runID = state.runtimeUpgradeRunID {
                                state.activity.cancel(runID)
                            }
                            streamed = true
                            // A second click and unrelated mutations must not overlap.
                            state.performRuntimeUpgrade()
                            if let sourceRequest { state.performSourceRuntimeSwitch(sourceRequest) }
                            let blocked = await state.runCommand(title: "Blocked during upgrade", arguments: ["fixture-mutation"], origin: "Fixture")
                            precondition(blocked.exitCode == 75)
                        }
                        if state.runtimeUpgradeRunID == nil { break }
                    }
                    precondition(state.runtimeUpgradeRunID == nil, "upgrade must finish")
                    let calls = state.activity.entries.filter { !priorIDs.contains($0.id) && $0.category == "upgrade" }
                    let skipped = ["equal", "newer", "source", "source-stale-consent"].contains(scenario)
                    precondition(calls.count == (skipped ? 0 : 1), "exactly one upgrade or no mutation for preserved runtimes")
                    if !skipped { precondition(streamed, "upgrade progress must be live: \(state.runtimeUpgradeOutput)") }
                    if ["failure", "cancelled", "unverified", "source-failure", "source-launcher", "source-stale-consent"].contains(scenario) {
                        guard case .failed = state.runtimeUpgradeState else { fatalError("upgrade failure must be reported") }
                    } else {
                        precondition(state.runtimeUpgradeState == .idle)
                    }
                    if scenario == "success" {
                        precondition(state.installedRuntimeVersion == "1.0.1" && state.availableRuntimeUpdate == nil)
                        await show("runtime-upgrade-complete", AnyView(AppSettingsView()))
                    }
                    if switching {
                        precondition((try? Data(contentsOf: sourceCLI)) == sourceBytes, "source checkout must not be replaced")
                        precondition(FileManager.default.fileExists(atPath: sourceMarker.path), "source marker remains untouched")
                    }
                    if scenario == "source-switch" {
                        precondition(!state.sourceDevelopmentRuntimeDetected && state.installedRuntimeVersion == "1.0.1", "release selected after switch despite old source marker")
                        let reopened = AppState(gatewayListenerTrust: { _ in true })
                        await reopened.refreshInstalledRuntimeVersion()
                        precondition(!reopened.sourceDevelopmentRuntimeDetected && reopened.installedRuntimeVersion == "1.0.1", "source marker must not block future app launches")
                        await show("source-runtime-switch-complete", AnyView(AppSettingsView()))
                    }
                    let resumed = await state.cli.run(arguments: ["--version"], mutation: false)
                    precondition(resumed.succeeded, "runner lock must be released on every outcome")
                    let auditResumed = await state.audit.isAvailable
                    precondition(auditResumed, "audit reader must resume on every outcome")
                    for marker in [fixture.appendingPathComponent("fail-upgrade"), fixture.appendingPathComponent("unchanged-upgrade"), fixture.appendingPathComponent("source-switch-fixture"), fixture.appendingPathComponent("unchanged-launcher"), sourceMarker] {
                        try? FileManager.default.removeItem(at: marker)
                    }
                    print("PASS automatic runtime upgrade: \(scenario)")
                }
                // Exercise the production preflight, Activity output, retry binding,
                // and views against a disposable V2 service. No live agent is stopped.
                let agent = fixture.appendingPathComponent("bin/opencode")
                let script = """
                #!/usr/bin/python3
                from pathlib import Path
                import sys
                root = Path(__file__).resolve().parent.parent
                if sys.argv[1:] == ["--version"]:
                    print("2.2.5")
                elif sys.argv[1:] == ["service", "stop"]:
                    (root / "opencode-stop-called").touch()
                    (root / "opencode-running").unlink(missing_ok=True)
                else:
                    sys.exit(64)
                """
                try! Data(script.utf8).write(to: agent)
                try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agent.path)
                try! Data().write(to: fixture.appendingPathComponent("opencode-running"))
                UserDefaults.standard.set(fixture.appendingPathComponent("bin/defenseclaw").path, forKey: CLIRunner.pathOverrideKey)
                await state.cli.invalidateBinaryCache()
                try! Data("1.0.0".utf8).write(to: versionFile)
                await state.refreshInstalledRuntimeVersion()
                let release = ReleaseInfo(tag: "1.0.1", version: "1.0.1", assetName: "", assetURL: "", assetSHA256: "", htmlURL: "https://example.invalid/release", notes: "Fixture")
                state.availableRuntimeUpdate = release
                state.runtimeUpgradeState = .failed("defenseclaw upgrade exited 1. See Copy Full Upgrade Log in Settings.")
                await show("opencode-before", AnyView(AppSettingsView()))
                @MainActor func waitForUpgrade() async {
                    for _ in 0..<200 {
                        try? await Task.sleep(for: .milliseconds(100))
                        if state.runtimeUpgradeRunID == nil { return }
                    }
                    fatalError("upgrade did not finish")
                }
                state.performRuntimeUpgrade()
                await waitForUpgrade()
                guard let request = state.openCodeUpgradeRetry else { fatalError("OpenCode recovery action was not offered") }
                precondition(state.installedRuntimeVersion == "1.0.0", "preflight must not install anything")
                precondition(!FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-stop-called").path), "no service stop without consent")
                precondition(state.activity.entries.first?.output.contains("background server") == true, "reason is recorded in Activity")
                await show("opencode-after", AnyView(AppSettingsView()))
                // The parent test driver uses System Events for SwiftUI's remote
                // accessibility tree; in-process legacy AX children omit these controls.
                try! Data().write(to: fixture.appendingPathComponent("opencode-ui-ready"))
                for _ in 0..<300 {
                    if FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-dialog-open").path),
                       !FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-dialog-captured").path),
                       let host = window.contentView {
                        capture("opencode-confirmation", host)
                        try! Data().write(to: fixture.appendingPathComponent("opencode-dialog-captured"))
                    }
                    if FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-ui-cancelled").path) { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                precondition(FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-ui-cancelled").path), "native confirmation must be opened and cancelled")
                precondition(!FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-stop-called").path), "Cancel leaves OpenCode running")
                state.availableRuntimeUpdate = ReleaseInfo(tag: "1.0.2", version: "1.0.2", assetName: "", assetURL: "", assetSHA256: "", htmlURL: "", notes: "")
                state.stopOpenCodeAndUpgrade(request)
                precondition(state.openCodeUpgradeRetry == nil, "changed release invalidates stop consent")
                precondition(!FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-stop-called").path), "stale consent must not stop OpenCode")
                state.availableRuntimeUpdate = release
                state.performRuntimeUpgrade()
                await waitForUpgrade()
                state.stopOpenCodeAndUpgrade(state.openCodeUpgradeRetry!)
                await waitForUpgrade()
                precondition(state.installedRuntimeVersion == "1.0.1" && state.runtimeUpgradeState == .idle, "confirmed service stop resumes and verifies the runtime upgrade")
                precondition(FileManager.default.fileExists(atPath: fixture.appendingPathComponent("opencode-stop-called").path), "confirmed retry used service stop")
                precondition(state.activity.entries.first?.output.contains("OpenCode stopped") == true, "service stop and installer share Activity")
                await show("opencode-upgrade-complete", AnyView(AppSettingsView()))
                print("PASS OpenCode preflight, consent cancellation, stale release, and confirmed retry")
                print("PASS all native panel/form renders completed")
                fflush(stdout)
                app.terminate(nil)
                return
            }
            if ProcessInfo.processInfo.environment["PARITY_INSPECTION_ONLY"] == "1" {
                state.selectedPanel = .sandboxes
                await state.refreshSandboxes()
                let fixture = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEFENSECLAW_HOME"]!)
                let fixtureCLI = state.cli
                let read: SandboxInspectionStore.Reader = { binary, arguments in
                    await fixtureCLI.run(binary: binary == "openshell" ? fixture.appendingPathComponent("bin/openshell").path : binary,
                                         arguments: arguments, mutation: false)
                }
                let row = state.sandbox.sandboxes.first!
                let target = SandboxInspectionTarget(sandbox: row.name, gateway: "fixture", workspace: "default")
                let inspection = SandboxInspectionStore()
                await inspection.refresh(target: target, read: read)
                precondition(inspection.effective.value != nil && inspection.base.value != nil)
                precondition(inspection.destinations.value?.count == 2)
                precondition(inspection.sandboxLogs.value?.contains { $0.decision == "Blocked" } == true)
                precondition(inspection.effective.value!.fields.count > inspection.base.value!.fields.count)
                for tab in ["Overview", "Policy", "Network", "Activity & Logs"] {
                    await show("inspection-" + tab.replacingOccurrences(of: " ", with: "-"),
                               AnyView(SandboxInspectorView(row: row, initialTab: tab, store: inspection, readOverride: read)))
                }
                for scope in ["DefenseClaw", "Base", "History"] {
                    await show("inspection-policy-" + scope, AnyView(SandboxInspectorView(row: row, initialTab: "Policy",
                        initialPolicyScope: scope, initialRevision: scope == "History" ? 1 : nil, store: inspection, readOverride: read)))
                }
                await inspection.loadRevision(1, read: read)
                precondition(!SandboxInspectionDecoding.difference(inspection.revision.value!.fields, inspection.base.value!.fields).isEmpty)
                try! Data().write(to: fixture.appendingPathComponent("inspection-fail"))
                await inspection.refresh(target: target, read: read)
                precondition(inspection.effective.note.hasPrefix("Stale:"))
                await show("inspection-stale", AnyView(SandboxInspectorView(row: row, initialTab: "Policy", store: inspection, readOverride: read)))
                try! FileManager.default.removeItem(at: fixture.appendingPathComponent("inspection-fail"))
                await inspection.refresh(target: target, read: read)
                precondition(inspection.effective.error.isEmpty)
                print("PASS inspection policy/base/history, destination and blocked-log fixtures; stale state and recovery")
                print("PASS all native panel/form renders completed")
                fflush(stdout); app.terminate(nil); return
            }
            if ProcessInfo.processInfo.environment["PARITY_SANDBOX_ONLY"] == "1" {
                let fixture = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEFENSECLAW_HOME"]!)
                let wizard = TUIWizards.all.first { $0.id == "sandbox" }!
                @MainActor func pressDefaultAction() {
                    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil,
                                                characters: "\r", charactersIgnoringModifiers: "\r",
                                                isARepeat: false, keyCode: 36)!
                    precondition(window.performKeyEquivalent(with: event), "wizard default action must be reachable")
                }
                for failingStage in ["", "setup", "image", "doctor"] {
                    let marker = fixture.appendingPathComponent("fail-sandbox-" + failingStage)
                    if !failingStage.isEmpty { try! Data().write(to: marker) }
                    let host = NSHostingView(rootView: WizardSheet(wizard: wizard).id(UUID()).environment(state))
                    window.contentView = host
                    window.setContentSize(NSSize(width: 660, height: 660))
                    window.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .seconds(1))
                    if failingStage.isEmpty { capture("sandbox-form", host) }
                    pressDefaultAction()
                    try? await Task.sleep(for: .milliseconds(500))
                    if failingStage.isEmpty { capture("sandbox-review", host) }
                    let previousIDs = Set(state.activity.entries.map(\.id))
                    pressDefaultAction()
                    var streamed = false
                    var completed = false
                    let expectedCount = failingStage == "setup" ? 1 : (failingStage == "image" ? 2 : 3)
                    for _ in 0..<160 {
                        try? await Task.sleep(for: .milliseconds(100))
                        let active = state.activity.entries.filter { !previousIDs.contains($0.id) && $0.category == "setup" }
                        if !streamed, active.contains(where: { $0.status == .running && $0.output.contains("Fixture sandbox setup progress") }) {
                            streamed = true
                            if failingStage.isEmpty { capture("sandbox-progress", host) }
                        }
                        if active.count >= expectedCount && active.allSatisfy({ !$0.status.isActive }) {
                            completed = true
                            try? await Task.sleep(for: .milliseconds(500))
                            break
                        }
                    }
                    precondition(completed && streamed, "wizard must stream output and finish within deadline")
                    let calls = state.activity.entries.filter { !previousIDs.contains($0.id) && $0.category == "setup" }
                        .sorted { $0.startedAt < $1.startedAt }
                    precondition(calls.count == expectedCount, "no follow-up stage may run after failure")
                    precondition(calls.last!.status == (failingStage.isEmpty ? .succeeded : .failed))
                    precondition(calls.first!.command.contains("--install-openshell"))
                    capture("sandbox-" + (failingStage.isEmpty ? "success" : "failed-" + failingStage), host)
                    if !failingStage.isEmpty { try! FileManager.default.removeItem(at: marker) }
                    print("PASS sandbox wizard sequence: \(failingStage.isEmpty ? "success" : failingStage + " failure"), live output, Activity, stop on failure")
                }
                print("PASS all native panel/form renders completed")
                fflush(stdout)
                app.terminate(nil)
                return
            }
            state.installedRuntimeVersion = "1.0.14"
            state.runtimeRootCommands = ["emergency-stop", "version"]
            await show("palette", AnyView(CommandPaletteView()))
            var managedHealth = HealthSnapshot()
            managedHealth.subsystems = [.init(name: "guardrail", state: "running", detail: nil,
                                               details: ["inspection_available": "true", "inspection_verified": "false"])]
            managedHealth.observabilityRows = ["activity", "control"].map {
                .init(name: "managed-ai-defense-ao-\($0)", target: "v8", scope: "process", kind: "otlp",
                      state: "healthy", signals: "traces", routing: "", endpoint: "")
            }
            await show("agent-inspect-v2", AnyView(AIDefenseStatusCard(
                inspection: .managedV2, health: managedHealth, reachable: true
            ).frame(width: 620).padding()))
            let stop = try! await EmergencyStopStatus.decode(state.gateway.emergencyStopData())
            precondition(stop.active && stop.strictestMode == "halt" && stop.activeDirectives?.count == 1)
            await show("emergency-stop", AnyView(EmergencyStopSheet(status: stop, refresh: {})))
            await state.refreshAlerts()
            let panels: [(PanelID, AnyView)] = [
                (.overview, AnyView(OverviewView())), (.alerts, AnyView(AlertsView())),
                (.logs, AnyView(LogsView())), (.audit, AnyView(AuditView())),
                (.activity, AnyView(ActivityView())), (.skills, AnyView(SkillsView())),
                (.mcps, AnyView(MCPsView())), (.plugins, AnyView(PluginsView())),
                (.tools, AnyView(ToolsView())), (.policies, AnyView(PoliciesView())),
                (.sandboxes, AnyView(SandboxesView())), (.inventory, AnyView(InventoryView())),
                (.aiDiscovery, AnyView(AIDiscoveryView())), (.aiRuntime, AnyView(AIRuntimeView())),
                (.routing, AnyView(RuntimeFeaturesView(area: .routing))),
                (.substrate, AnyView(RuntimeFeaturesView(area: .substrate))),
                (.registries, AnyView(RegistriesView())), (.setup, AnyView(SetupView()))
            ]
            for (panel, view) in panels {
                state.selectedPanel = panel
                await show(panel.rawValue, AnyView(NavigationStack { view }))
            }
            let discovery = try! await state.gateway.aiUsage()
            precondition(discovery.modelRows.count == 1, "fixture model must be separate from product rows")
            precondition(discovery.signals.contains { $0.claudeDesktopSummary.contains("Cowork unknown") },
                         "the gateway fixture must preserve unknown Cowork status")
            await show("inventory-ide", AnyView(InventoryView(initialCategory: .idePlugins)))
            await show("inventory-identities", AnyView(InventoryView(initialCategory: .agents)))
            await show("models", AnyView(LocalModelsView(models: discovery.modelRows, search: "")))
            state.selectedPanel = .sandboxes
            await state.refreshSandboxes()
            precondition(!state.sandbox.sandboxes.isEmpty, "fixture must supply a sandbox")
            let folder = state.sandbox.sandboxes[0].project
            state.sandbox.sandboxes[0].workdirMode = "mount"
            precondition(state.sandbox.liveMountHolder(folder: folder) != nil)
            await show("sandbox-conflict", AnyView(SandboxLaunchSheet(
                choices: SandboxHarness.choices(configured: ["codex"]), backends: [],
                defaultFolder: folder, copyOnlyNote: "", reviewRemoval: { _ in fatalError("render only") }
            )))
            await state.refreshSandboxes()
            await state.unblockSandboxDestination(host: "example.invalid", sandbox: "fixture-codex", always: false)
            let fixture = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEFENSECLAW_HOME"]!)
            try! Data().write(to: fixture.appendingPathComponent("offline"))
            await state.refreshSandboxes()
            precondition(!state.sandbox.error.isEmpty && !state.sandbox.sandboxes.isEmpty,
                         "unavailable gateway must retain rows and disclose stale state")
            precondition(!state.sandboxActionsAvailable, "stale sandbox data must disable decisions even with cached healthy gateway status")
            let activityCount = state.activity.entries.count
            await state.unblockSandboxDestination(host: "example.invalid", sandbox: "fixture-codex", always: false)
            precondition(state.activity.entries.count == activityCount, "stale decision must not execute a command")
            await show("sandboxes-unavailable", AnyView(SandboxesView()))
            try! FileManager.default.removeItem(at: fixture.appendingPathComponent("offline"))
            await state.refreshSandboxes()
            precondition(state.sandbox.error.isEmpty, "sandbox refresh recovers after fixture outage")
            precondition(state.sandboxActionsAvailable, "fresh sandbox data restores decisions")
            for (name, tab) in [("general", AppSettingsTab.general), ("monitoring", .monitoring),
                                ("notifications", .notifications), ("connection", .connection)] {
                state.selectedSettingsTab = tab
                await show("settings-" + name, AnyView(AppSettingsView()))
            }
            for (index, wizard) in TUIWizards.all.enumerated() {
                await show("wizard-\(index)", AnyView(WizardSheet(wizard: wizard)))
            }
            await show("redaction", AnyView(RedactionPolicySheet()))
            print("PASS all native panel/form renders completed")
            fflush(stdout)
            app.terminate(nil)
        }
        app.run()
    }
}
