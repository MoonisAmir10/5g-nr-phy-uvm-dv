#!/usr/bin/env python3
"""Python batch regression runner & status collector for 5G NR PHY UVM DV."""

from __future__ import annotations

import argparse
import datetime as _dt
import json
import re
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent

ALLOWED_TESTS = (
    "nr_ral_test",
    "nr_directed_phy_test",
    "nr_rand_stress_test",
    "nr_error_corner_test",
    "nr_cdv_closure_test",
)

CMODEL_SRCS = (
    "cmodel/src/nr_crc.cpp",
    "cmodel/src/nr_scrambler.cpp",
    "cmodel/src/nr_modulator.cpp",
    "cmodel/src/nr_re_mapper.cpp",
    "cmodel/src/nr_ifft_cp.cpp",
    "cmodel/src/nr_rx_analyzer.cpp",
    "cmodel/src/nr_dpi.cpp",
)

COV_METRICS = (
    "Assertions|Branches|Conditions|Covergroups|Covergroup Bins|"
    "Directives|Expressions|FSM States|FSM Transitions|Statements|Toggles"
)


def parse_vcover_summary_text(text: str) -> dict[str, Any]:
    """Extract metric percentages/counts and total coverage from a vcover report."""
    metrics: dict[str, dict[str, Any]] = {}
    total_pct: float | None = None
    pat_5 = re.compile(rf"^\s*({COV_METRICS})\s+(\d+)\s+(\d+|na)\s+(\d+|na)\s+\d+\s+([0-9.]+)%")
    pat_4 = re.compile(rf"^\s*({COV_METRICS})\s+(\d+)\s+(\d+|na)\s+(\d+|na)\s+([0-9.]+)%")
    pat_tot = re.compile(r"Total [Cc]overage.*?:\s+([0-9.]+)%")
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        m = pat_5.match(line) or pat_4.match(line)
        if m:
            bins = int(m.group(2))
            hits = None if m.group(3) == "na" else int(m.group(3))
            misses = None if m.group(4) == "na" else int(m.group(4))
            pct = float(m.group(5))
            metrics[m.group(1)] = {"bins": bins, "hits": hits, "misses": misses, "pct": pct}
        mt = pat_tot.search(line)
        if mt:
            total_pct = float(mt.group(1))
    return {"metrics": metrics, "total_pct": total_pct}


def parse_phase4_transcript(transcript_path: Path) -> list[dict[str, Any]]:
    """Parse multi-run QuestaSim UVM CDV transcript into structured per-run records."""
    if not transcript_path.exists():
        return []
    runs: list[dict[str, Any]] = []
    cur: dict[str, Any] | None = None

    pat_hdr = re.compile(r"Phase 4 CDV Run:\s+(\S+)\s+\(([^)]*)\)")
    pat_test_seed = re.compile(r"^(.+)_s(\d+)$")
    pat_sb = re.compile(r"\[SB_SUMMARY\]\s+PASS:\s+(\d+)\s+slot\(s\) verified.*max unclipped EVM=([0-9.]+)%")
    pat_cov = re.compile(r"\[COV_SUMMARY\]\s+Functional Coverage:\s+cg_phy_slot=([0-9.]+)%\s+cg_err_events=([0-9.]+)%")
    pat_err = re.compile(r"#\s+UVM_ERROR\s*:\s*(\d+)")
    pat_fat = re.compile(r"#\s+UVM_FATAL\s*:\s*(\d+)")

    def _finalize(entry: dict[str, Any]) -> None:
        uvm_err = entry["uvm_errors"] or 0
        uvm_fat = entry["uvm_fatals"] or 0
        sva_err = entry["sva_errors"]
        entry["status"] = "PASS" if (uvm_err == 0 and uvm_fat == 0 and sva_err == 0 and entry["saw_summary"]) else "FAIL"
        runs.append(entry)

    for raw in transcript_path.read_text(errors="replace").splitlines():
        line = raw.rstrip("\r")
        mh = pat_hdr.search(line)
        if mh:
            if cur is not None:
                _finalize(cur)
            tag = mh.group(1)
            mts = pat_test_seed.match(tag)
            tname = mts.group(1) if mts else tag
            seed = int(mts.group(2)) if mts else 101
            cur = {
                "run_tag": tag,
                "test_name": tname,
                "seed": seed,
                "plusargs": mh.group(2).strip(),
                "slots_verified": 0,
                "max_evm_pct": None,
                "cg_phy_slot_pct": None,
                "cg_err_events_pct": None,
                "uvm_errors": 0,
                "uvm_fatals": 0,
                "sva_errors": 0,
                "saw_summary": False,
                "status": "UNKNOWN",
            }
            continue
        if cur is None:
            continue
        msb = pat_sb.search(line)
        if msb:
            cur["slots_verified"] = int(msb.group(1))
            cur["max_evm_pct"] = float(msb.group(2))
        mcov = pat_cov.search(line)
        if mcov:
            cur["cg_phy_slot_pct"] = float(mcov.group(1))
            cur["cg_err_events_pct"] = float(mcov.group(2))
        me = pat_err.search(line)
        if me:
            cur["uvm_errors"] = int(me.group(1))
            cur["saw_summary"] = True
        mf = pat_fat.search(line)
        if mf:
            cur["uvm_fatals"] = int(mf.group(1))
            cur["saw_summary"] = True
        if "** Error:" in line or "_SVA]" in line:
            cur["sva_errors"] += 1

    if cur is not None:
        _finalize(cur)
    return runs


def parse_mutation_summary(mut_dir: Path) -> dict[str, Any]:
    """Summarize Phase 4 `ifdef BUG_* mutation audit logs."""
    if not mut_dir.exists():
        return {"total": 0, "caught": 0, "detection_pct": 0.0, "mutants": []}
    mutants: list[dict[str, Any]] = []
    caught = 0
    for log_path in sorted(mut_dir.glob("mut_*.log")):
        bug = log_path.stem.removeprefix("mut_")
        txt = log_path.read_text(errors="replace")
        m_err = re.search(r"#\s*UVM_ERROR\s*:\s*(\d+)", txt)
        m_fat = re.search(r"#\s*UVM_FATAL\s*:\s*(\d+)", txt)
        uvm_err = int(m_err.group(1)) if m_err else 0
        uvm_fat = int(m_fat.group(1)) if m_fat else 0
        sva_hits = sum(1 for l in txt.splitlines() if ("_SVA]" in l or "** Error:" in l))
        is_caught = (uvm_err > 0) or (uvm_fat > 0) or (sva_hits > 0)
        if is_caught:
            caught += 1
        mutants.append({
            "bug_macro": bug,
            "log_file": str(log_path),
            "uvm_errors": uvm_err,
            "uvm_fatals": uvm_fat,
            "sva_hits": sva_hits,
            "status": "CAUGHT" if is_caught else "MISSED",
        })
    total = len(mutants)
    return {
        "total": total,
        "caught": caught,
        "detection_pct": round((100.0 * caught / total) if total else 0.0, 2),
        "mutants": mutants,
    }


def collect_regression_summary(
    root: Path = ROOT,
    command_runs: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Aggregate Verilator, QuestaSim CDV, coverage, and mutation results into a JSON dict."""
    p4_dir = root / "build" / "questa" / "phase4"
    mut_dir = root / "build" / "questa" / "mutations"

    questa_runs = parse_phase4_transcript(p4_dir / "transcript")

    rtl_raw = parse_vcover_summary_text((p4_dir / "phase4_rtl_raw_summary.txt").read_text(errors="replace")) if (p4_dir / "phase4_rtl_raw_summary.txt").exists() else {"metrics": {}, "total_pct": None}
    rtl_signed = parse_vcover_summary_text((p4_dir / "phase4_rtl_summary.txt").read_text(errors="replace")) if (p4_dir / "phase4_rtl_summary.txt").exists() else {"metrics": {}, "total_pct": None}
    all_sum = parse_vcover_summary_text((p4_dir / "phase4_all_summary.txt").read_text(errors="replace")) if (p4_dir / "phase4_all_summary.txt").exists() else {"metrics": {}, "total_pct": None}
    mut_sum = parse_mutation_summary(mut_dir)

    verilator_bin = root / "build" / "obj_nr_pdsch" / "Vtb_nr_pdsch_dpi"
    cmodel_bin = root / "build" / "test_cmodel"

    total_slots = sum(r["slots_verified"] for r in questa_runs)
    all_questa_pass = bool(questa_runs) and all(r["status"] == "PASS" for r in questa_runs)
    mut_all_caught = (mut_sum["total"] > 0) and (mut_sum["caught"] == mut_sum["total"])

    return {
        "generated_at_utc": _dt.datetime.now(_dt.timezone.utc).isoformat(timespec="seconds"),
        "project_root": str(root),
        "overall_status": "PASS" if (all_questa_pass and mut_all_caught) else "INCOMPLETE",
        "questa_cdv_runs": questa_runs,
        "questa_totals": {
            "num_runs": len(questa_runs),
            "passed_runs": sum(1 for r in questa_runs if r["status"] == "PASS"),
            "failed_runs": sum(1 for r in questa_runs if r["status"] != "PASS"),
            "total_slots_verified": total_slots,
        },
        "coverage_summary": {
            "rtl_raw_total_pct": rtl_raw["total_pct"],
            "rtl_signedoff_total_pct": rtl_signed["total_pct"],
            "rtl_signedoff_metrics": rtl_signed["metrics"],
            "functional_covergroup_bins": all_sum["metrics"].get("Covergroup Bins"),
            "sva_assertions": all_sum["metrics"].get("Assertions"),
        },
        "mutation_audit": mut_sum,
        "artifacts_present": {
            "verilator_sim_bin": verilator_bin.exists(),
            "cmodel_unit_bin": cmodel_bin.exists(),
            "phase4_merged_ucdb": (p4_dir / "phase4_merged.ucdb").exists(),
            "phase4_signedoff_ucdb": (p4_dir / "phase4_signedoff.ucdb").exists(),
        },
        "command_runs": command_runs or [],
    }


def build_single_seed_cmd(
    test_name: str,
    seed: int = 101,
    num_slots: int | None = None,
    root: Path = ROOT,
) -> list[str]:
    """Validate parameters and build a single-test QuestaSim invocation command."""
    if test_name not in ALLOWED_TESTS:
        raise ValueError(f"Unsupported test_name '{test_name}'. Allowed: {', '.join(ALLOWED_TESTS)}")
    if isinstance(seed, bool) or not isinstance(seed, int) or seed <= 0 or seed > 2_147_483_647:
        raise ValueError(f"Invalid seed '{seed}'. Must be integer in [1, 2147483647].")
    run_tag = f"{test_name}_s{seed}"
    cmd = [
        str(root / "scripts" / "run_questa_wsl.sh"),
        "--run-name", run_tag,
        "--do", "sim/run_uvm.do",
        "--test", test_name,
        "--seed", str(seed),
        "--dpi-lib", "nr_dpi",
        "--dpi-src", *CMODEL_SRCS,
    ]
    if num_slots is not None:
        if isinstance(num_slots, bool) or not isinstance(num_slots, int) or num_slots <= 0 or num_slots > 500:
            raise ValueError(f"Invalid num_slots '{num_slots}'. Must be integer in [1, 500].")
        cmd.extend(["--vsim-args", f"+NUM_SLOTS={num_slots}"])
    return cmd


def _exec_cmd(cmd: list[str], cwd: Path, dry_run: bool) -> dict[str, Any]:
    t0 = time.monotonic()
    if dry_run:
        return {"cmd": cmd, "dry_run": True, "returncode": 0, "duration_s": 0.0, "stdout_tail": ""}
    proc = subprocess.run(cmd, cwd=str(cwd), capture_output=True, text=True)
    dt = round(time.monotonic() - t0, 2)
    tail = "\n".join((proc.stdout + "\n" + proc.stderr).splitlines()[-25:])
    return {"cmd": cmd, "dry_run": False, "returncode": proc.returncode, "duration_s": dt, "stdout_tail": tail}


def run_single_seed(
    test_name: str,
    seed: int = 101,
    num_slots: int | None = None,
    dry_run: bool = True,
    root: Path = ROOT,
) -> dict[str, Any]:
    """Run or dry-run one allowlisted UVM test seed via run_questa_wsl.sh."""
    cmd = build_single_seed_cmd(test_name=test_name, seed=seed, num_slots=num_slots, root=root)
    res = _exec_cmd(cmd, cwd=root, dry_run=dry_run)
    res["test_name"] = test_name
    res["seed"] = seed
    res["run_dir"] = str(root / "build" / "questa" / f"{test_name}_s{seed}")
    return res


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="5G NR PHY UVM DV Batch Regression Orchestrator")
    parser.add_argument("--mode", choices=("collect", "verilator", "questa", "full"), default="collect")
    parser.add_argument("--test", default=None, help="Optional single UVM test name for --mode questa")
    parser.add_argument("--seeds", default="101", help="Comma-separated SV seeds when --test is given")
    parser.add_argument("--num-slots", type=int, default=None, help="Optional +NUM_SLOTS override")
    parser.add_argument("--dry-run", action="store_true", help="Return planned commands without executing tools")
    parser.add_argument("--output", default=str(ROOT / "reports" / "regression_summary.json"))
    args = parser.parse_args(argv)

    cmd_results: list[dict[str, Any]] = []
    if args.mode in ("verilator", "full"):
        cmd_results.append(_exec_cmd(["make", "lint-rtl", "test-rtl-verilator"], cwd=ROOT, dry_run=args.dry_run))

    if args.mode in ("questa", "full"):
        if args.test:
            seeds = [int(s.strip()) for s in args.seeds.split(",") if s.strip()]
            for s in seeds:
                cmd_results.append(run_single_seed(args.test, seed=s, num_slots=args.num_slots, dry_run=args.dry_run))
        else:
            cmd_results.append(_exec_cmd(["make", "phase4-cdv"], cwd=ROOT, dry_run=args.dry_run))

    summary = collect_regression_summary(root=ROOT, command_runs=cmd_results)
    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(summary, indent=2) + "\n")
    print(
        f"Wrote {out_path} (status={summary['overall_status']}, "
        f"runs={summary['questa_totals']['passed_runs']}/{summary['questa_totals']['num_runs']}, "
        f"mutants={summary['mutation_audit']['caught']}/{summary['mutation_audit']['total']})"
    )
    any_fail = any(r.get("returncode", 0) != 0 for r in cmd_results)
    return 1 if any_fail else 0


if __name__ == "__main__":
    sys.exit(main())
