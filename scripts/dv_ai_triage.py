#!/usr/bin/env python3
"""Automated DV failure triage, UCDB coverage hole miner, and UVM constraint advisor."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_LOG_DIR = ROOT / "build" / "questa" / "mutations"
DEFAULT_P4_DIR = ROOT / "build" / "questa" / "phase4"

# Maps normalized signature patterns -> (root_cause_category, suspected_rtl, triage_hint)
TRIAGE_RULES: tuple[tuple[re.Pattern[str], str, list[str], str], ...] = (
    (re.compile(r"\[SB_DATA\].*tap=1"), "RTL_DATAPATH_CRC", ["rtl/phy/nr_crc_gen.sv"],
     "Stage-1 CRC tap mismatch; check TS 38.212 CRC-24A/16 generator polynomial and LFSR seed."),
    (re.compile(r"\[SB_DATA\].*tap=2"), "RTL_DATAPATH_SCRAM", ["rtl/phy/nr_gold_scrambler.sv"],
     "Stage-2 Gold scrambler tap mismatch; check Nc=1600 offset, c_init RNTI/N_ID bit mapping, and symbol re-init."),
    (re.compile(r"\[SB_DATA\].*tap=3"), "RTL_DATAPATH_QAM", ["rtl/phy/nr_qam_mapper.sv"],
     "Stage-3 QAM symbol tap mismatch; check Q2.14 constellation LUT scaling and Gray bit-tuple slicing."),
    (re.compile(r"\[SB_DATA\].*tap=4"), "RTL_DATAPATH_RE_DMRS", ["rtl/phy/nr_re_dmrs_mapper.sv"],
     "Stage-4 RE/DM-RS grid tap mismatch; check even/odd pilot subcarrier placement and PRB offset skip."),
    (re.compile(r"\[SB_DATA\].*tap=0"), "RTL_DATAPATH_IFFT_IQ", ["rtl/phy/nr_ifft_cp.sv", "rtl/top/nr_pdsch_tx_top.sv"],
     "End-to-end IQ output mismatch; inspect Radix-2^2 twiddle sign/conjugation, Q2.14 saturation, and CP indexing."),
    (re.compile(r"(\[NR_PHY_SVA\]|\[SB_LEN\])"), "PHY_PROTOCOL_SVA", ["rtl/phy/nr_ifft_cp.sv", "rtl/common/axis_skid_buf.sv"],
     "PHY beat count, TLAST, or TUSER[7] slot-start invariant violated under SVA / scoreboard length check."),
    (re.compile(r"\[AXIS_SVA\]"), "AXIS_HANDSHAKE_SVA", ["rtl/common/axis_skid_buf.sv", "rtl/top/nr_pdsch_tx_top.sv"],
     "AXI4-Stream TVALID/payload mutated while TREADY==0 or synchronous clear_i timing race occurred."),
    (re.compile(r"\[SB_EVM\]"), "EVM_CONSTELLATION_MISMATCH", ["rtl/phy/nr_qam_mapper.sv", "rtl/phy/nr_ifft_cp.sv"],
     "Downlink IQ EVM or constellation power deviated from C++17 reference beyond unclipped tolerance."),
    (re.compile(r"\[SB_FAIL\]"), "SB_SLOT_FAIL", ["tb/uvm/env/nr_scoreboard.sv"],
     "End-of-test scoreboard summary flagged failing slots."),
    (re.compile(r"(\[RAL_|uvm_reg_)"), "RAL_CSR_MISMATCH", ["rtl/csr/nr_axi4l_csr.sv"],
     "AXI4-Lite CSR reset, W1C sticky clear, or read/write mirror mismatch against nr_reg_block."),
    (re.compile(r"(UVM_FATAL|\[TIMEOUT\])"), "TIMEOUT_OR_FATAL", ["tb/uvm/seq/nr_vseqs.sv", "rtl/top/nr_pdsch_tx_top.sv"],
     "Simulation watchdog timeout or UVM_FATAL; verify slot_cfg capacity check vs. TB byte length and ready/valid flow."),
)

SVA_TARGET_HINTS: dict[str, tuple[str, str]] = {
    "a_axil_aw_stable": ("rtl/csr/nr_axi4l_csr.sv", "Issue back-to-back overlapping AW/W transfers while bready==0 in axi4l_driver so awready deasserts under awvalid."),
    "a_axil_w_stable":  ("rtl/csr/nr_axi4l_csr.sv", "Drive W-before-AW writes back-to-back while bready==0 to exercise wready==0 backpressure."),
    "a_axil_ar_stable": ("rtl/csr/nr_axi4l_csr.sv", "Issue pipelined AR reads while rvalid && !rready to hold arready==0 during active arvalid."),
}


def normalize_failure_line(line: str) -> str:
    """Strip log prefix, simulation timestamps, and varying sample indices while keeping tap=N."""
    s = re.sub(r"^#\s*", "", line.strip())
    s = re.sub(r"@\s*\d+", "@ <TIME>", s)
    s = re.sub(r"\b(idx|got|exp|rtl|ref)=\S+", r"\1=<VAL>", s)
    s = re.sub(r"\bbeat\s+\d+", "beat <N>", s)
    s = re.sub(r"\brecorded\s+\d+\s+failing", "recorded <N> failing", s)
    s = re.sub(r"\d+(?:\.\d+)?%", "<PCT>%", s)
    return s


def classify_signature(norm_sig: str) -> tuple[str, list[str], str]:
    """Map normalized signature to (category, suspected_rtl_files, triage_hint)."""
    for pat, cat, rtl_files, hint in TRIAGE_RULES:
        if pat.search(norm_sig):
            return cat, list(rtl_files), hint
    return "OTHER_DV_ERROR", ["tb/uvm/env/nr_scoreboard.sv"], "Inspect raw simulation log context around first UVM_ERROR."


def cluster_failures(log_paths: list[Path]) -> list[dict[str, Any]]:
    """Cluster UVM_ERROR / UVM_FATAL / SVA error signatures across simulation logs."""
    clusters: dict[str, dict[str, Any]] = {}
    for lp in sorted(log_paths):
        if not lp.is_file():
            continue
        txt = lp.read_text(errors="replace")
        for raw in txt.splitlines():
            line = raw.rstrip("\r").strip()
            is_uvm_err = ("UVM_ERROR" in line and "[UVM/REPORT/SERVER]" not in line and not re.search(r"UVM_ERROR\s*:", line))
            is_uvm_fat = ("UVM_FATAL" in line and "[UVM/REPORT/SERVER]" not in line and not re.search(r"UVM_FATAL\s*:", line))
            is_sva_err = ("_SVA]" in line or "Assertion error" in line or "** Error:" in line)
            if not (is_uvm_err or is_uvm_fat or is_sva_err):
                continue

            norm = normalize_failure_line(line)
            cat, rtl_files, hint = classify_signature(norm)
            cid_hash = hashlib.sha1(f"{cat}:{norm}".encode()).hexdigest()[:8]
            cid = f"CL-{cid_hash}"
            if cid not in clusters:
                clusters[cid] = {
                    "cluster_id": cid,
                    "category": cat,
                    "normalized_signature": norm,
                    "suspected_rtl": rtl_files,
                    "triage_hint": hint,
                    "hit_count": 0,
                    "affected_logs": [],
                    "sample_raw_line": re.sub(r"^#\s*", "", line),
                }
            c = clusters[cid]
            c["hit_count"] += 1
            if lp.name not in c["affected_logs"]:
                c["affected_logs"].append(lp.name)

    return sorted(clusters.values(), key=lambda x: (-x["hit_count"], x["cluster_id"]))


def _parse_rtl_du_holes(code_cov_path: Path, threshold_pct: float) -> list[dict[str, Any]]:
    holes: list[dict[str, Any]] = []
    if not code_cov_path.exists():
        return holes
    cur_du: str | None = None
    pat_row = re.compile(
        r"^\s*(Statements|Branches|Conditions|Expressions|FSM States|FSM Transitions|Toggles)\s+"
        r"(\d+)\s+(\d+)\s+(\d+)\s+([0-9.]+)%"
    )
    for raw in code_cov_path.read_text(errors="replace").splitlines():
        line = raw.rstrip("\r")
        if line.strip().startswith("=== Design Unit:"):
            cur_du = line.split(":", 1)[1].strip().replace("work.", "")
            continue
        m = pat_row.match(line)
        if m and cur_du:
            metric = m.group(1)
            bins, hits, misses, pct = int(m.group(2)), int(m.group(3)), int(m.group(4)), float(m.group(5))
            if misses > 0 and pct < threshold_pct:
                holes.append({
                    "scope": "rtl",
                    "module": cur_du,
                    "metric": metric,
                    "hits": hits,
                    "total": bins,
                    "misses": misses,
                    "pct": pct,
                    "detail": f"{cur_du} {metric} at {pct:.2f}% ({hits}/{bins}, {misses} misses)",
                })
    return holes


def _parse_sva_holes(sva_cov_path: Path) -> list[dict[str, Any]]:
    holes: list[dict[str, Any]] = []
    if not sva_cov_path.exists():
        return holes
    in_results = False
    pending_name: str | None = None
    for raw in sva_cov_path.read_text(errors="replace").splitlines():
        line = raw.rstrip("\r").strip()
        if line.startswith("ASSERTION RESULTS:"):
            in_results = True
            pending_name = None
            continue
        if not in_results:
            continue
        if line.startswith("/"):
            pending_name = line
        elif pending_name and re.match(r"^\d+\s+\d+$", line):
            fails, passes = (int(x) for x in line.split())
            if passes == 0:
                short = pending_name.rsplit("/", 1)[-1]
                mod = SVA_TARGET_HINTS.get(short, ("tb/sva/", ""))[0]
                holes.append({
                    "scope": "sva",
                    "module": mod or "sva",
                    "metric": "AssertionPassZero",
                    "hits": passes,
                    "total": 1,
                    "misses": 1,
                    "pct": 0.0,
                    "detail": f"{pending_name} has Pass Count=0 (Failure Count={fails})",
                })
            pending_name = None
    return holes


def _parse_func_holes(func_cov_path: Path, threshold_pct: float) -> list[dict[str, Any]]:
    holes: list[dict[str, Any]] = []
    if not func_cov_path.exists():
        return holes
    cur_cg: str | None = None
    cur_cp: str | None = None
    for raw in func_cov_path.read_text(errors="replace").splitlines():
        line = raw.rstrip("\r").strip()
        if line.startswith("TYPE "):
            cur_cg = line.split()[1].rsplit("/", 1)[-1]
            cur_cp = None
        elif line.startswith(("Coverpoint ", "Cross ")):
            parts = line.split()
            cur_cp = parts[1]
            m_pct = re.search(r"([0-9.]+)%", line)
            if m_pct and float(m_pct.group(1)) < threshold_pct:
                pct = float(m_pct.group(1))
                holes.append({
                    "scope": "functional",
                    "module": cur_cg or "cg",
                    "metric": cur_cp,
                    "hits": 0,
                    "total": 1,
                    "misses": 1,
                    "pct": pct,
                    "detail": f"{cur_cg}.{cur_cp} at {pct:.2f}% (< {threshold_pct:.1f}%)",
                })
        elif line.startswith("bin ") and cur_cp:
            m_bin = re.match(r"^bin\s+(\S+)\s+(\d+)\s+", line)
            if m_bin and int(m_bin.group(2)) == 0:
                holes.append({
                    "scope": "functional",
                    "module": f"{cur_cg}.{cur_cp}",
                    "metric": "UncoveredBin",
                    "hits": 0,
                    "total": 1,
                    "misses": 1,
                    "pct": 0.0,
                    "detail": f"Uncovered functional bin {cur_cg}.{cur_cp}::{m_bin.group(1)} (hits=0)",
                })
    return holes


def extract_coverage_holes(
    phase4_dir: Path = DEFAULT_P4_DIR,
    threshold_pct: float = 95.0,
    scope_filter: str = "all",
) -> list[dict[str, Any]]:
    """Collect RTL, SVA zero-pass, and functional coverage holes below threshold_pct."""
    holes: list[dict[str, Any]] = []
    if scope_filter in ("all", "rtl"):
        holes.extend(_parse_rtl_du_holes(phase4_dir / "phase4_rtl_code_cov.txt", threshold_pct))
    if scope_filter in ("all", "sva"):
        holes.extend(_parse_sva_holes(phase4_dir / "phase4_sva_cov.txt"))
    if scope_filter in ("all", "functional"):
        holes.extend(_parse_func_holes(phase4_dir / "phase4_func_cov.txt", threshold_pct))
    return sorted(holes, key=lambda h: (h["pct"], -h["misses"], h["module"]))


def suggest_uvm_constraints(
    holes: list[dict[str, Any]],
    target_module: str | None = None,
    hole_metric: str | None = None,
) -> list[dict[str, str]]:
    """Recommend targeted UVM sequences/constraints for each matched coverage hole."""
    recs: list[dict[str, str]] = []
    for h in holes:
        mod = h["module"]
        met = h["metric"]
        if target_module and target_module.lower() not in mod.lower():
            continue
        if hole_metric and hole_metric.lower() not in met.lower():
            continue

        if h["scope"] == "sva":
            aname = h["detail"].split(" has ")[0].rsplit("/", 1)[-1]
            target_rtl, action = SVA_TARGET_HINTS.get(
                aname,
                ("tb/sva/", f"Add directed protocol stimulus exercising `{aname}` antecedent."),
            )
            file_hint = "tb/uvm/agents/axi4l_agent/axi4l_driver.sv"
        elif "FSM Transitions" in met:
            file_hint = "tb/uvm/seq/nr_vseqs.sv"
            target_rtl = f"rtl/**/{mod}.sv"
            action = (
                f"Sweep mid-slot CTRL.SOFT_RST delays tightly across {mod} sub-states "
                f"(ST_DMRS_SKIP / ST_BITREV) with stall_profile=3 burst backpressure."
            )
        elif "Toggles" in met:
            file_hint = "tb/uvm/seq/nr_vseqs.sv"
            target_rtl = f"rtl/**/{mod}.sv"
            action = (
                f"Drive full-range dynamic bit patterns on {mod} (e.g., upper RNTI/N_ID bits, "
                f"max PERF_CYC/PKT_CNT saturation or read-only tie-offs verification)."
            )
        elif "Conditions" in met or "Expressions" in met or "Branches" in met:
            file_hint = "tb/uvm/agents/axis_agent/axis_driver.sv"
            target_rtl = f"rtl/**/{mod}.sv"
            action = (
                f"Pair DBG_TAP_SEL={{TAP_CRC,TAP_SCRAM}} and interleaved AXI-Lite/AXIS backpressure "
                f"in nr_cdv_closure_vseq to exercise remaining {met} terms in {mod}."
            )
        elif "Statements" in met and "nr_phy_pkg" in mod:
            file_hint = "rtl/pkg/nr_phy_pkg.sv"
            target_rtl = "rtl/pkg/nr_phy_pkg.sv"
            action = "Audit helper branches in nr_phy_pkg (e.g., shift==0 edge in calc_tb_cap or wrap unused paths)."
        else:
            file_hint = "tb/uvm/seq/nr_vseqs.sv"
            target_rtl = mod
            action = f"Add constrained-random corner bins targeting {mod} ({met})."

        recs.append({
            "module": mod,
            "scope": h["scope"],
            "metric": met,
            "current_pct": f"{h['pct']:.2f}%",
            "edit_target": file_hint,
            "rtl_ref": target_rtl,
            "recommendation": action,
        })
    return recs


def write_triage_outputs(
    clusters: list[dict[str, Any]],
    holes: list[dict[str, Any]],
    suggestions: list[dict[str, str]],
    output_md: Path,
    output_json: Path,
    threshold_pct: float,
) -> dict[str, Any]:
    """Write machine-readable triage_summary.json and Markdown triage_report.md."""
    payload = {
        "threshold_pct": threshold_pct,
        "failure_clusters_count": len(clusters),
        "coverage_holes_count": len(holes),
        "failure_clusters": clusters,
        "coverage_holes": holes,
        "uvm_constraint_suggestions": suggestions,
    }
    output_json.parent.mkdir(parents=True, exist_ok=True)
    output_md.parent.mkdir(parents=True, exist_ok=True)
    output_json.write_text(json.dumps(payload, indent=2) + "\n")

    md = [
        "# Phase 5 AI / MCP Verification Triage Report (`nr_pdsch_tx_top`)",
        "",
        f"> Audited mutation logs + Phase 4 merged/signed-off QuestaSim 2024.1 coverage reports (hole threshold `< {threshold_pct:.1f}%`).",
        "",
        "## 1. Clustered Failure Signatures (Mutation Regression Corpus)",
        "",
        "| Cluster ID | Category | Hits | Affected Logs | Suspected RTL | Normalized Signature |",
        "| :--- | :--- | :---: | :--- | :--- | :--- |",
    ]
    for c in clusters:
        logs = ", ".join(c["affected_logs"][:3]) + ("..." if len(c["affected_logs"]) > 3 else "")
        rtl = ", ".join(f"`{r}`" for r in c["suspected_rtl"])
        sig = c["normalized_signature"].replace("|", "\\|")[:88]
        md.append(f"| `{c['cluster_id']}` | `{c['category']}` | {c['hit_count']} | {logs} | {rtl} | `{sig}` |")

    md += [
        "",
        "## 2. Extracted Coverage Holes & Targeted UVM Recommendations",
        "",
        f"Total extracted holes below `{threshold_pct:.1f}%` (or zero-pass SVA): **{len(holes)}**",
        "",
        "| Scope | Module / Object | Metric | Hit / Total (%) | Recommended UVM Action (`tb/uvm/...`) |",
        "| :--- | :--- | :--- | :---: | :--- |",
    ]
    for h, s in zip(holes, suggestions):
        md.append(
            f"| `{h['scope']}` | `{h['module']}` | `{h['metric']}` | `{h['hits']}/{h['total']} ({h['pct']:.2f}%)` | {s['recommendation']} |"
        )
    output_md.write_text("\n".join(md) + "\n")
    return payload


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="5G NR PHY UVM DV Failure Triage & Coverage Miner")
    parser.add_argument("--log-dir", default=str(DEFAULT_LOG_DIR))
    parser.add_argument("--phase4-dir", default=str(DEFAULT_P4_DIR))
    parser.add_argument("--threshold", type=float, default=95.0)
    parser.add_argument("--output-md", default=str(ROOT / "reports" / "triage_report.md"))
    parser.add_argument("--output-json", default=str(ROOT / "reports" / "triage_summary.json"))
    args = parser.parse_args(argv)

    log_dir = Path(args.log_dir)
    logs = sorted(log_dir.glob("*.log")) if log_dir.exists() else []
    clusters = cluster_failures(logs)
    holes = extract_coverage_holes(Path(args.phase4_dir), threshold_pct=args.threshold, scope_filter="all")
    suggestions = suggest_uvm_constraints(holes)
    write_triage_outputs(clusters, holes, suggestions, Path(args.output_md), Path(args.output_json), args.threshold)
    print(f"Wrote {args.output_md} & {args.output_json} (clusters={len(clusters)}, holes={len(holes)})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
