#!/usr/bin/env python3
"""Run the assembled source plugin regressions; no native server/provider use."""
import hashlib
import importlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest

from suite_support import PLUGIN_ROOT, TEST_ROOT


MODULES = (
    "test_spawn_admission", "test_resource_admission", "test_frontier", "test_router", "test_agy_session_learner", "test_host", "test_receipts",
    "test_budget_guidance", "test_lock_inheritance", "test_hook_parity", "test_advice_cleanup",
    "test_hook_status", "test_hook_status_legacy", "test_hook_status_residual", "test_bootstrap", "test_entry_integration",
    "test_memory_policy",
    "test_file_identity", "test_host_v2", "test_v2_runtime", "test_migration",
    "test_execution_manifest", "test_publication_journal", "test_writer_fence",
    "test_fenced_relay", "test_operation_gateway", "test_operation_probe",
    "test_operation_recovery_probe", "test_execution_context", "test_parser_context",
    "test_publication_coordinator", "test_settlement", "test_proxy_execution",
    "test_runner_publication", "test_zero_intent_retry", "test_worker_fairness", "test_runtime_routing", "test_runner_reconnect", "test_runner_planning", "test_runner_durable", "test_plan_publication", "test_learner_plan", "test_runner_legacy_entry", "test_runner_legacy_dispatch",
    "test_legacy_acceptance", "test_legacy_expired_update", "test_legacy_completed_remember", "test_legacy_report_dates", "test_legacy_cli",
    'test_runner_residual_dispatch',
    'test_residual_driver',
    'test_residual_cache',
    'test_residual_cleanup',
    'test_residual_crashes',
    'test_residual_status_retention',
    'test_residual_independent',
    'test_residual_context_acceptance',
    'test_residual_runtime_compatibility',
    'test_reviewed_accounting',
    'test_residual_policy',
    'test_residual_publication_contract',
    'test_learner_residual',
)
FSYNC_MODULES = {"test_host", "test_agy_session_learner", "test_migration", "test_execution_context", "test_parser_context",
                 "test_publication_coordinator", "test_settlement", "test_runner_publication", "test_zero_intent_retry", "test_runner_reconnect", "test_runner_planning", "test_plan_publication",
                 "test_legacy_acceptance", "test_legacy_expired_update", "test_legacy_completed_remember", "test_residual_context_acceptance", "test_residual_runtime_compatibility", "test_learner_residual",
                 "test_residual_driver", "test_residual_independent", "test_residual_crashes", "test_reviewed_accounting"}

def run_module(name):
    module = importlib.import_module(name)
    suite = unittest.defaultTestLoader.loadTestsFromModule(module)
    output = io.StringIO()
    result = unittest.TextTestRunner(stream=output, verbosity=2).run(suite)
    row = {"module": name, "tests": result.testsRun, "failures": len(result.failures),
           "errors": len(result.errors), "skipped": len(result.skipped)}
    if not result.wasSuccessful():
        print(output.getvalue()[-12000:], flush=True)
    print(json.dumps(row), flush=True)
    return int(not result.wasSuccessful())


def source_hashes():
    return {str(path.relative_to(PLUGIN_ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted(PLUGIN_ROOT.rglob("*"))
            if path.is_file() and path.suffix in {".py", ".json", ".md", ".yaml"}}


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--module" and sys.argv[2] in MODULES:
        return run_module(sys.argv[2])
    if len(sys.argv) != 1:
        raise SystemExit("Usage: run_suite.py")
    before = source_hashes()
    results = []
    for name in MODULES:
        # The original tests use overlapping module aliases. Fresh processes
        # guarantee each group imports the actual repository package independently.
        child = subprocess.run(
            [sys.executable, "-B", str(Path(__file__).resolve()), "--module", name],
            cwd=TEST_ROOT, env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"),
            # These suites repeatedly fsync migrated cohorts or process-death
            # fixtures. Allow scheduling delay on a busy development host;
            # production command deadlines remain independently tested.
            capture_output=True, text=True, timeout=900 if name in FSYNC_MODULES else 180)
        try:
            row = json.loads(child.stdout.splitlines()[-1])
            if row["module"] != name or (child.returncode and not (row["failures"] or row["errors"])):
                raise ValueError("inconsistent child result")
        except (ValueError, IndexError, KeyError):
            row = {"module": name, "tests": 0, "failures": 0, "errors": 1, "skipped": 0}
        results.append(row)
        print(json.dumps(row), flush=True)
        if child.returncode:
            print((child.stdout + child.stderr)[-12000:], flush=True)
    after = source_hashes()
    report = {
        "plugin_root": str(PLUGIN_ROOT),
        "plugin_version": json.loads((PLUGIN_ROOT / ".codex-plugin/plugin.json").read_text())["version"],
        "tests": sum(row["tests"] for row in results),
        "failures": sum(row["failures"] for row in results),
        "errors": sum(row["errors"] for row in results),
        "modules": results,
        "source_sha256": after,
        "source_unchanged_during_run": before == after,
        "module_isolation": "separate Python subprocess per group",
    }
    (TEST_ROOT / "results.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({key: report[key] for key in ("plugin_version", "tests", "failures", "errors")}))
    return int(bool(report["failures"] or report["errors"] or before != after))


if __name__ == "__main__":
    raise SystemExit(main())
