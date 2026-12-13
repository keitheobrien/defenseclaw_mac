#!/usr/bin/env python3
"""Read-only contract tests against the selected runtime; no live config or daemon."""
import importlib.util
import sys
import json
import tempfile
import subprocess
import os
import unittest
from pathlib import Path
from unittest.mock import patch
from defenseclaw.config import Config, PerConnectorGuardrailConfig
from defenseclaw.tui.policy_panel import read_policy_catalog

ROOT = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("bridge", ROOT / "DefenseClawMac/Resources/policy_catalog_bridge.py")
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


class PolicyCatalogBridgeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.cfg = Config(data_dir=self.temp.name, policy_dir=self.temp.name + "/policies")
        self.cfg.guardrail.mode = "action"
        self.cfg.guardrail.block_at = "MEDIUM"
        self.cfg.guardrail.connectors = {"codex": PerConnectorGuardrailConfig(mode="action", block_at="HIGH")}

    def catalog(self):
        return bridge.snapshot(self.cfg, '{"packs":[{"name":"open","builtin":true,"profile":"open"}]}')

    def test_seven_views_scopes_and_read_only_details(self):
        before = list(Path(self.temp.name).rglob("*"))
        data = self.catalog()
        self.assertEqual(set(v["id"] for v in data["views"]),
                         {"posture", "optin", "chains", "families", "policies", "packs", "sandbox_packs"})
        self.assertIn("codex", data["scopes"])
        for view in data["views"]:
            self.assertFalse(view["error"], view["error"])
            for row in view["rows"]:
                self.assertEqual(len(row["cells"]), len(view["columns"]))
                self.assertTrue(row["detail"])
                if view["id"] in ("chains", "families", "sandbox_packs"):
                    self.assertFalse(row["actions"])
        self.assertEqual(before, list(Path(self.temp.name).rglob("*")), "catalog reads must not write")

    def test_threshold_scope_weakening_and_command_separation(self):
        views = self.catalog()["views"]
        posture = next(v for v in views if v["id"] == "posture")
        codex = next(r for r in posture["rows"] if r["cells"][0] == "codex")
        weaker = next(a for a in codex["actions"] if a["arguments"] == ["guardrail", "block-at", "CRITICAL", "--connector", "codex"])
        self.assertTrue(weaker["weaker"])
        self.assertIn("HIGH+ → CRITICAL", weaker["consequence"])
        approval = next(a for a in codex["actions"] if a["arguments"][:3] == ["guardrail", "hilt", "off"])
        self.assertEqual(approval["arguments"][-3:], ["--connector", "codex", "--yes"])
        policy = next(v for v in views if v["id"] == "policies")
        edits = [a for r in policy["rows"] for a in r["actions"] if a["group"].startswith("Policy")]
        self.assertTrue(edits)
        for action in edits:
            self.assertEqual(action["arguments"][:3], ["policy", "edit", "guardrail"])
            self.assertIn("inactive policy", action["consequence"])

    def test_unscoped_approval_preview_checks_every_affected_connector(self):
        from dataclasses import replace
        read = read_policy_catalog(self.cfg)
        global_row = next(row for row in read.postures if row.scope == "global")
        connector = next(row for row in read.postures if row.scope == "codex")
        read.postures = [replace(global_row, hilt="off"),
                         replace(connector, scope="codex", hilt="MEDIUM+"),
                         replace(connector, scope="claudecode", hilt="off")]
        with patch("defenseclaw.tui.policy_panel.read_policy_catalog", return_value=read):
            data = self.catalog()
        rows = next(view for view in data["views"] if view["id"] == "posture")["rows"]
        global_actions = next(row for row in rows if row["cells"][0] == "global")["actions"]
        off = next(action for action in global_actions if action["arguments"][:3] == ["guardrail", "hilt", "off"])
        self.assertTrue(off["weaker"], "global off must not hide weakening a connector override")
        self.assertIn("codex", off["consequence"])
        self.assertIn("every active connector", off["consequence"])
        self.assertIn("global default stays", off["consequence"])
        own = next(row for row in rows if row["cells"][0] == "claudecode")
        own_off = next(action for action in own["actions"] if action["arguments"][:3] == ["guardrail", "hilt", "off"])
        self.assertFalse(own_off["weaker"], "a scoped command must not inherit another connector's weakening")

    def test_active_policy_changes_live_unified_thresholds(self):
        from dataclasses import replace
        catalog = read_policy_catalog(self.cfg)
        catalog.policies = [replace(row, active=True) for row in catalog.policies]
        with patch("defenseclaw.tui.policy_panel.read_policy_catalog", return_value=catalog):
            data = self.catalog()
        edits = [a for v in data["views"] if v["id"] == "policies" for r in v["rows"] for a in r["actions"] if a["group"].startswith("Policy")]
        self.assertTrue(edits)
        for action in edits:
            self.assertNotIn("-p", action["arguments"])
            self.assertIn("tool calls", action["consequence"])
            self.assertIn("prompts", action["consequence"])

    def test_partial_errors_are_visible_and_sandbox_failure_is_not_empty_success(self):
        read = read_policy_catalog(self.cfg)
        read.posture_error = "Synthetic unreadable rule file"
        with patch("defenseclaw.tui.policy_panel.read_policy_catalog", return_value=read):
            data = bridge.snapshot(self.cfg, sandbox_error="Synthetic sandbox unavailable")
        self.assertIn("Synthetic unreadable", next(v for v in data["views"] if v["id"] == "posture")["error"])
        self.assertIn("Synthetic sandbox unavailable", next(v for v in data["views"] if v["id"] == "sandbox_packs")["error"])
        self.assertTrue(next(v for v in data["views"] if v["id"] == "policies")["rows"])

    def test_secret_flow_summary_is_live_or_says_unavailable(self):
        """policy_panel._load_secret_flow: tracked sessions and recent hits are the gateway's."""
        packs = '{"packs":[{"name":"open","builtin":true,"profile":"open"}]}'

        def flow_rows(data):
            chains = next(view for view in data["views"] if view["id"] == "chains")
            return [row["cells"][1] for row in chains["rows"] if not row["cells"][0]]

        live = bridge.snapshot(self.cfg, packs, secret_flow_json=json.dumps({
            "tracked_sessions": 3,
            "recent_hits": [{"time": "2026-12-12T10:11:12Z", "action": "alert", "kind": "egress",
                             "program": "curl", "host": "example.test", "sets": ["credentials"]}],
        }))
        rows = flow_rows(live)
        self.assertIn("── tracked sessions: 3", rows)
        self.assertTrue(any("curl->example.test" in row for row in rows), rows)
        self.assertFalse(any("none recorded" in row for row in rows), rows)
        quiet = flow_rows(bridge.snapshot(self.cfg, packs, secret_flow_json='{"tracked_sessions":0,"recent_hits":null}'))
        self.assertIn("── recent hits: none recorded", quiet)
        for payload in ({"secret_flow_error": "gateway not reachable"}, {}, {"secret_flow_json": "[1]"}, {"secret_flow_json": "{"}):
            down = flow_rows(bridge.snapshot(self.cfg, packs, **payload))
            self.assertTrue(any(row.startswith("── hits: unavailable: ") for row in down), down)
            self.assertFalse(any("none recorded" in row for row in down), "an unread gateway must not read as no hits")

    def test_single_connector_protection_changes_the_global_pack(self):
        """policy_panel._protection_flow uses command_connector: no --connector on a single-connector install."""
        self.cfg.guardrail.connectors = {}
        self.cfg.guardrail.connector = "codex"
        data = self.catalog()
        scoped = [view for view in data["views"] if view["id"] == "optin" and view["scope"] not in ("", "global")]
        actions = [action for view in scoped for row in view["rows"] for action in row["actions"]]
        if not actions:
            self.skipTest("this runtime lists no connector scope or opt-in pack for a single-connector config")
        for action in actions:
            self.assertEqual(action["arguments"][:3], ["guardrail", "protection", "enable"])
            self.assertNotIn("--connector", action["arguments"])
            self.assertIn("This install has one connector, so this changes the global pack.", action["consequence"])
        # A multi-connector install keeps the connector scope.
        self.cfg.guardrail.connectors = {"codex": PerConnectorGuardrailConfig(mode="action")}
        multi = [action for view in self.catalog()["views"] if view["id"] == "optin" and view["scope"] == "codex"
                 for row in view["rows"] for action in row["actions"]]
        self.assertTrue(multi)
        for action in multi:
            self.assertEqual(action["arguments"][-2:], ["--connector", "codex"])

    def test_header_headlines_and_custom_folder_template(self):
        data = self.catalog()
        self.assertTrue(data["header"].startswith("● "), data["header"])
        headlines = {(view["id"], view["scope"]): view["headline"] for view in data["views"]}
        self.assertEqual(headlines[("sandbox_packs", "")], "New sandboxes use the open pack (sandbox.pack); change it in Setup.")
        self.assertTrue(headlines[("optin", "codex")].startswith("Scope: codex"), headlines[("optin", "codex")])
        self.assertFalse(any("▾" in text for text in headlines.values()), "the scope picker replaces the dropdown mark")
        for view_id in ("posture", "packs"):
            for row in next(view for view in data["views"] if view["id"] == view_id)["rows"]:
                templates = [action for action in row["actions"] if action.get("customFolder")]
                self.assertEqual(len(templates), 1, row["cells"])
                template = templates[0]
                self.assertEqual(template["arguments"][:3], ["guardrail", "use-pack", "{folder}"])
                self.assertNotIn("validationArguments", template, "the app adds validation once a folder is chosen")
                self.assertIn("{folder}", template["consequence"])
                self.assertTrue(template["mutation"])
        chains = next(view for view in data["views"] if view["id"] == "chains")
        self.assertFalse(any(action for row in chains["rows"] for action in row["actions"]))

    def test_old_runtime_reports_actionable_error_without_traceback(self):
        root = Path(self.temp.name)
        package = root / "defenseclaw"
        (package / "tui").mkdir(parents=True)
        (package / "__init__.py").write_text("")
        (package / "tui/__init__.py").write_text("")
        (package / "config.py").write_text("def load():\n    return None\n")
        env = dict(os.environ, PYTHONPATH=str(root), PYTHONDONTWRITEBYTECODE="1")
        result = subprocess.run([sys.executable, str(ROOT / "DefenseClawMac/Resources/policy_catalog_bridge.py")],
                                input="{}", text=True, capture_output=True, env=env, timeout=10)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Settings > Connection", result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertFalse(result.stdout)


if __name__ == "__main__":
    unittest.main()
