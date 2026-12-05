#!/usr/bin/env python3
"""Pytest suite validating regression aggregation, AI failure triage, and stdio MCP tools."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = ROOT / "scripts"
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import dv_ai_triage as triage
import run_regression as reg


def test_collect_regression_summary(tmp_path: Path) -> None:
    """Verify regression collector accurately summarizes Phase 4 CDV runs & mutations."""
    out_json = tmp_path / "regression_summary.json"
    rc = reg.main(["--mode", "collect", "--output", str(out_json)])
    assert rc == 0
    assert out_json.exists()
    data = json.loads(out_json.read_text())

    assert data["overall_status"] == "PASS"
    assert data["questa_totals"]["num_runs"] == 7
    assert data["questa_totals"]["passed_runs"] == 7
    assert data["questa_totals"]["failed_runs"] == 0
    assert data["questa_totals"]["total_slots_verified"] > 90

    cov = data["coverage_summary"]
    assert cov["rtl_signedoff_total_pct"] >= 95.0
    assert cov["rtl_raw_total_pct"] >= 90.0
    assert cov["functional_covergroup_bins"]["pct"] == 100.0
    assert cov["functional_covergroup_bins"]["bins"] == 82

    mut = data["mutation_audit"]
    assert mut["total"] == 10
    assert mut["caught"] == 10
    assert mut["detection_pct"] == 100.0


def test_run_regression_dry_run_and_validation() -> None:
    """Verify single-seed command construction, +NUM_SLOTS passthrough, and input guardrails."""
    res = reg.run_single_seed("nr_rand_stress_test", seed=404, num_slots=15, dry_run=True)
    assert res["dry_run"] is True
    assert res["returncode"] == 0
    cmd = res["cmd"]
    assert "--test" in cmd and "nr_rand_stress_test" in cmd
    assert "--seed" in cmd and "404" in cmd
    assert "--vsim-args" in cmd and "+NUM_SLOTS=15" in cmd

    try:
        reg.build_single_seed_cmd("invalid_test_name", seed=101)
        raise AssertionError("Expected ValueError for disallowed test_name")
    except ValueError:
        pass


def test_ai_triage_clusters_all_mutation_logs(tmp_path: Path) -> None:
    """Verify real 10-mutation logs cluster cleanly into domain-specific root causes."""
    mut_dir = ROOT / "build" / "questa" / "mutations"
    logs = sorted(mut_dir.glob("mut_*.log"))
    assert len(logs) == 10

    clusters = triage.cluster_failures(logs)
    assert len(clusters) >= 6
    categories = {c["category"] for c in clusters}
    assert "RTL_DATAPATH_CRC" in categories
    assert "RTL_DATAPATH_SCRAM" in categories
    assert "RTL_DATAPATH_QAM" in categories
    assert "RTL_DATAPATH_RE_DMRS" in categories
    assert "RTL_DATAPATH_IFFT_IQ" in categories
    assert "PHY_PROTOCOL_SVA" in categories
    assert "RAL_CSR_MISMATCH" in categories

    # Ensure every single mutant log is represented in at least one cluster
    represented = {fname for c in clusters for fname in c["affected_logs"]}
    assert represented == {p.name for p in logs}

    md_out = tmp_path / "triage.md"
    json_out = tmp_path / "triage.json"
    rc = triage.main([
        "--log-dir", str(mut_dir),
        "--phase4-dir", str(ROOT / "build" / "questa" / "phase4"),
        "--threshold", "95.0",
        "--output-md", str(md_out),
        "--output-json", str(json_out),
    ])
    assert rc == 0
    assert md_out.exists() and json_out.exists()


def test_coverage_hole_extraction_and_synthetic_func_misses(tmp_path: Path) -> None:
    """Verify Phase 4 RTL/SVA hole mining plus synthetic functional covergroup miss parsing."""
    p4_dir = ROOT / "build" / "questa" / "phase4"
    holes_all = triage.extract_coverage_holes(p4_dir, threshold_pct=95.0, scope_filter="all")
    assert any(h["scope"] == "rtl" and h["module"] == "nr_axi4l_csr" for h in holes_all)
    assert any(h["scope"] == "rtl" and h["module"] == "nr_ifft_cp" for h in holes_all)
    assert any(h["scope"] == "sva" and "a_axil_aw_stable" in h["detail"] for h in holes_all)
    # Phase 4 functional bins are 82/82 (0 misses)
    assert not any(h["scope"] == "functional" for h in holes_all)

    recs = triage.suggest_uvm_constraints(holes_all, target_module="nr_ifft_cp", hole_metric="FSM Transitions")
    assert len(recs) >= 1
    assert "nr_vseqs.sv" in recs[0]["edit_target"]

    # Synthetic uncovered functional bin check
    synth_dir = tmp_path / "p4_synth"
    synth_dir.mkdir()
    (synth_dir / "phase4_func_cov.txt").write_text(
        "TYPE /nr_env_pkg/nr_cov_collector/cg_phy_slot 90.00% 100 - Uncovered\n"
        "    Coverpoint cp_fft_size 66.67% 100 - Uncovered\n"
        "        bin fft256 0 1 - Uncovered\n"
    )
    func_holes = triage.extract_coverage_holes(synth_dir, threshold_pct=95.0, scope_filter="functional")
    assert len(func_holes) == 2
    assert any("fft256" in h["detail"] for h in func_holes)


def _mcp_exchange(requests: list[dict]) -> list[dict]:
    """Run scripts/dv_mcp_server.py over stdio JSON-RPC 2.0 and parse responses."""
    stdin_payload = "\n".join(json.dumps(r) for r in requests) + "\n"
    proc = subprocess.run(
        [sys.executable, str(SCRIPTS_DIR / "dv_mcp_server.py")],
        input=stdin_payload,
        capture_output=True,
        text=True,
        check=True,
    )
    return [json.loads(line) for line in proc.stdout.splitlines() if line.strip()]


def test_mcp_server_end_to_end_stdio() -> None:
    """Validate initialize, notifications, ping, tools/list, all 5 tools/call, and JSON-RPC errors."""
    reqs = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 2, "method": "ping"},
        {"jsonrpc": "2.0", "id": 3, "method": "tools/list"},
        {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "get_regression_status", "arguments": {}}},
        {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "list_coverage_holes", "arguments": {"threshold_pct": 95.0, "scope_filter": "rtl"}}},
        {"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "inspect_failure_cluster", "arguments": {"category": "RAL_CSR_MISMATCH"}}},
        {"jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": {"name": "suggest_uvm_constraints", "arguments": {"target_module": "nr_axi4l_csr"}}},
        {"jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": {"name": "run_single_test_seed", "arguments": {"test_name": "nr_directed_phy_test", "seed": 202, "dry_run": True}}},
        {"jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": {"name": "run_single_test_seed", "arguments": {"test_name": "bogus_test", "seed": 101}}},
        {"jsonrpc": "2.0", "id": 10, "method": "nonexistent/method"},
    ]
    resps = _mcp_exchange(reqs)
    by_id = {r["id"]: r for r in resps}

    # Notification produces no extra message -> exact 10 replies
    assert len(resps) == 10
    assert by_id[1]["result"]["serverInfo"]["name"] == "nr-phy-dv-mcp"
    assert by_id[2]["result"] == {}

    tool_names = [t["name"] for t in by_id[3]["result"]["tools"]]
    assert tool_names == [
        "get_regression_status",
        "list_coverage_holes",
        "inspect_failure_cluster",
        "suggest_uvm_constraints",
        "run_single_test_seed",
    ]

    status_payload = json.loads(by_id[4]["result"]["content"][0]["text"])
    assert status_payload["overall_status"] == "PASS"
    assert status_payload["mutation_audit"]["caught"] == 10

    holes_payload = json.loads(by_id[5]["result"]["content"][0]["text"])
    assert holes_payload["count"] > 0
    assert all(h["scope"] == "rtl" for h in holes_payload["holes"])

    ral_payload = json.loads(by_id[6]["result"]["content"][0]["text"])
    assert ral_payload["cluster_count"] == 1
    assert ral_payload["clusters"][0]["suspected_rtl"] == ["rtl/csr/nr_axi4l_csr.sv"]

    sug_payload = json.loads(by_id[7]["result"]["content"][0]["text"])
    assert sug_payload["count"] >= 1

    seed_payload = json.loads(by_id[8]["result"]["content"][0]["text"])
    assert seed_payload["dry_run"] is True
    assert seed_payload["seed"] == 202

    assert by_id[9]["error"]["code"] == -32602
    assert by_id[10]["error"]["code"] == -32601
