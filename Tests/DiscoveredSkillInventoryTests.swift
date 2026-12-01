import Foundation

@main
struct DiscoveredSkillInventoryTests {
    static func expect(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }
    static func main() {
        let digest = String(repeating: "a", count: 64)
        let evidence: [String: Any] = ["type": "skill_entry", "basename": "review", "path_hash": "path-one", "origin": "user",
            "raw_path": "/private/not-for-display", "skill": ["scope": "plugin", "location": "~/.agents/skills/review",
                "content_hash": digest, "content_status": "ok", "manifest_hash": digest, "manifest_size": 512,
                "author": "Example author", "description": "Review changes", "version": "2",
                "plugin": ["id": "review@example", "version": "3", "author": "Example publisher", "enabled": false]]]
        let signal = AISignalDecoding.decode(["signal_id": "one", "product": "Claude Code", "supported_connector": "claudecode",
            "state": "active", "detector": "skill", "partial": true, "coverage_reason": "cap_exceeded", "evidence": [evidence]])
        let rows = DiscoveredSkillInventory.rows(from: [signal])
        expect(rows.count == 1, "one skill entry decodes")
        let row = rows[0]
        expect(row.facts.contentHash == digest && row.facts.manifestSize == 512, "hashes and manifest size preserved")
        expect(row.facts.pluginEnabled == false && row.facts.pluginID == "review@example", "disabled plugin is not unknown")
        expect(row.searchText.contains("Example author") && row.searchText.contains("review@example"), "metadata searchable")
        expect(!String(describing: row).contains("not-for-display"), "raw paths never enter the model")
        expect(DiscoveredSkillInventory.coverageNote([signal])?.contains("cap_exceeded") == true, "partial coverage retained")
        var other = signal; other.signalID = "two"; other.product = "Codex"; other.sandboxName = "demo"
        expect(DiscoveredSkillInventory.rows(from: [signal, other]).count == 2, "same content across products remains separate")
        expect(DiscoveredSkillInventory.rows(from: [signal, signal]).count == 1, "duplicate signal not duplicated")
        let old = AISignalDecoding.decode(["evidence": [["type": "skill_entry", "basename": "legacy"]]])
        expect(old.skillEvidence.count == 1 && old.skillEvidence[0].contentStatus.isEmpty, "old runtime evidence retained without inventing metadata")
        expect(old.skillEvidence[0].pluginEnabled == nil, "missing enabled is unknown")
        expect(AISignalDecoding.decode([:]).skillEvidence.isEmpty, "older runtime remains compatible")
        let project = DiscoveredSkillInventory.decodeEvidence([["type": "skill_entry", "basename": "project",
            "skill": ["scope": "project", "location": "~/private/project", "content_hash": "bad hash", "content_status": "unreadable"]]])
        expect(project[0].location.isEmpty && project[0].contentHash.isEmpty && project[0].contentStatus == "unreadable", "project privacy and unreadable status")
        for status in ["symlink", "too_large", "unreadable", "future_status"] {
            let parsed = DiscoveredSkillInventory.decodeEvidence([["type": "skill_entry", "basename": "test", "skill": ["content_status": status]]])
            expect(parsed[0].contentStatus == status, "content failure remains visible")
        }
        let malformed = DiscoveredSkillInventory.decodeEvidence(["bad", ["type": "skill"], ["type": "skill_entry", "basename": "valid", "skill": "bad"]])
        expect(malformed.count == 1 && malformed[0].scope.isEmpty, "malformed members do not erase valid entries")
        let noRows = AISignalDecoding.decode(["detector": "skill", "partial": true, "coverage_reason": "permission_denied"])
        expect(DiscoveredSkillInventory.coverageNote([noRows]) != nil, "empty partial inventory is not a clean result")
        print("PASS discovered skill inventory contracts")
    }
}
