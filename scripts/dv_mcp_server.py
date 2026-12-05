#!/usr/bin/env python3
"""Lightweight stdio JSON-RPC 2.0 MCP server exposing 5G NR PHY UVM DV tools."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

# Ensure sibling scripts/ imports work regardless of working directory
SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import dv_ai_triage as triage
import run_regression as reg

ROOT = SCRIPT_DIR.parent

TOOLS_SPEC: list[dict[str, Any]] = [
    {
        "name": "get_regression_status",
        "description": "Return aggregated Verilator/QuestaSim CDV run pass/fail status, RTL & functional coverage, and 10-mutation detection summary.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "root_dir": {"type": "string", "description": "Optional override for project root path."}
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "list_coverage_holes",
        "description": "Mine QuestaSim RTL DU metrics below threshold_pct, zero-pass bind SVA assertions, and uncovered functional covergroup bins.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "threshold_pct": {"type": "number", "default": 95.0, "description": "Percentage threshold below which metrics are flagged as holes."},
                "scope_filter": {"type": "string", "enum": ["all", "rtl", "sva", "functional"], "default": "all"},
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "inspect_failure_cluster",
        "description": "Cluster UVM_ERROR / UVM_FATAL / SVA failures across simulation logs and filter by category or cluster_id.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "log_dir": {"type": "string", "description": "Directory containing *.log simulation transcripts."},
                "category": {"type": "string", "description": "Optional root-cause category filter (e.g., RTL_DATAPATH_CRC, RAL_CSR_MISMATCH)."},
                "cluster_id": {"type": "string", "description": "Optional exact CL-<hash> identifier."},
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "suggest_uvm_constraints",
        "description": "Suggest targeted UVM sequences, driver stall modes, or RTL checks for uncovered coverage holes.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target_module": {"type": "string", "description": "Optional RTL module/covergroup substring filter (e.g., nr_ifft_cp, nr_axi4l_csr)."},
                "hole_metric": {"type": "string", "description": "Optional metric substring filter (e.g., FSM Transitions, Toggles, Conditions)."},
                "threshold_pct": {"type": "number", "default": 95.0},
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "run_single_test_seed",
        "description": "Validate and execute (or dry-run) an allowlisted UVM test seed via run_questa_wsl.sh.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "test_name": {"type": "string", "enum": list(reg.ALLOWED_TESTS)},
                "seed": {"type": "integer", "default": 101},
                "num_slots": {"type": "integer", "description": "Optional +NUM_SLOTS override (1..500)."},
                "dry_run": {"type": "boolean", "default": True},
            },
            "required": ["test_name"],
            "additionalProperties": False,
        },
    },
]


def _jsonrpc_ok(req_id: Any, result: Any) -> dict[str, Any]:
    return {"jsonrpc": "2.0", "id": req_id, "result": result}


def _jsonrpc_err(req_id: Any, code: int, message: str) -> dict[str, Any]:
    return {"jsonrpc": "2.0", "id": req_id, "error": {"code": code, "message": message}}


def _tool_result(payload: Any, is_error: bool = False) -> dict[str, Any]:
    return {
        "content": [{"type": "text", "text": json.dumps(payload, indent=2)}],
        "isError": is_error,
    }


def dispatch_tool(name: str, args: dict[str, Any]) -> dict[str, Any]:
    """Execute one MCP tool call; raises ValueError for invalid parameters."""
    if name == "get_regression_status":
        root = Path(args["root_dir"]) if args.get("root_dir") else ROOT
        return _tool_result(reg.collect_regression_summary(root=root))

    if name == "list_coverage_holes":
        threshold = float(args.get("threshold_pct", 95.0))
        scope = str(args.get("scope_filter", "all"))
        if scope not in ("all", "rtl", "sva", "functional"):
            raise ValueError(f"Invalid scope_filter '{scope}'")
        holes = triage.extract_coverage_holes(ROOT / "build" / "questa" / "phase4", threshold, scope)
        return _tool_result({"threshold_pct": threshold, "scope_filter": scope, "count": len(holes), "holes": holes})

    if name == "inspect_failure_cluster":
        log_dir = Path(args["log_dir"]) if args.get("log_dir") else (ROOT / "build" / "questa" / "mutations")
        logs = sorted(log_dir.glob("*.log")) if log_dir.exists() else []
        clusters = triage.cluster_failures(logs)
        cat = args.get("category")
        cid = args.get("cluster_id")
        if cat:
            clusters = [c for c in clusters if c["category"] == cat]
        if cid:
            clusters = [c for c in clusters if c["cluster_id"] == cid]
        return _tool_result({"log_dir": str(log_dir), "cluster_count": len(clusters), "clusters": clusters})

    if name == "suggest_uvm_constraints":
        threshold = float(args.get("threshold_pct", 95.0))
        holes = triage.extract_coverage_holes(ROOT / "build" / "questa" / "phase4", threshold, "all")
        recs = triage.suggest_uvm_constraints(
            holes,
            target_module=args.get("target_module"),
            hole_metric=args.get("hole_metric"),
        )
        return _tool_result({"count": len(recs), "recommendations": recs})

    if name == "run_single_test_seed":
        test_name = str(args.get("test_name", ""))
        seed = args.get("seed", 101)
        num_slots = args.get("num_slots")
        dry_run = bool(args.get("dry_run", True))
        res = reg.run_single_seed(test_name=test_name, seed=seed, num_slots=num_slots, dry_run=dry_run, root=ROOT)
        return _tool_result(res)

    raise KeyError(name)


def handle_request(msg: dict[str, Any]) -> dict[str, Any] | None:
    """Process one JSON-RPC 2.0 request object; return None for notifications."""
    req_id = msg.get("id")
    method = msg.get("method", "")
    params = msg.get("params") or {}

    # JSON-RPC notifications (no 'id') expect no response
    if req_id is None and method.startswith("notifications/"):
        return None

    if method == "initialize":
        return _jsonrpc_ok(req_id, {
            "protocolVersion": "2024-11-05",
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "nr-phy-dv-mcp", "version": "1.0.0"},
        })
    if method == "ping":
        return _jsonrpc_ok(req_id, {})
    if method == "tools/list":
        return _jsonrpc_ok(req_id, {"tools": TOOLS_SPEC})
    if method == "tools/call":
        tname = params.get("name", "")
        targs = params.get("arguments") or {}
        if not isinstance(targs, dict):
            return _jsonrpc_err(req_id, -32602, "Tool arguments must be a JSON object")
        try:
            return _jsonrpc_ok(req_id, dispatch_tool(tname, targs))
        except KeyError:
            return _jsonrpc_err(req_id, -32602, f"Unknown MCP tool: '{tname}'")
        except ValueError as exc:
            return _jsonrpc_err(req_id, -32602, str(exc))

    return _jsonrpc_err(req_id, -32601, f"Method not found: '{method}'")


def main() -> int:
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError as exc:
            resp = _jsonrpc_err(None, -32700, f"Parse error: {exc}")
            sys.stdout.write(json.dumps(resp) + "\n")
            sys.stdout.flush()
            continue

        resp = handle_request(msg)
        if resp is not None:
            sys.stdout.write(json.dumps(resp) + "\n")
            sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())
