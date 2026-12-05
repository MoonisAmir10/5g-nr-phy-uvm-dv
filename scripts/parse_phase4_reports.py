#!/usr/bin/env python3
"""Parse Phase 4 QuestaSim UCDB coverage reports and 10-mutation logs."""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
P4_DIR = ROOT / "build" / "questa" / "phase4"
MUT_DIR = ROOT / "build" / "questa" / "mutations"
REP_DIR = ROOT / "reports"
EXCL_PATH = ROOT / "sim" / "phase4_exclusions.do"

MUTANTS = [
    ("BUG_CRC_POLY",       "nr_crc_gen.sv",        "nr_directed_phy_test", "Corrupted CRC-24A/CRC-16 generator polynomial"),
    ("BUG_SCRAM_NC_OFF1",  "nr_gold_scrambler.sv", "nr_directed_phy_test", "Gold LFSR fast-forward off by 1 cycle (N_c=1599)"),
    ("BUG_SCRAM_CINIT",    "nr_gold_scrambler.sv", "nr_directed_phy_test", "Corrupted N_ID LSB in c_init calculation"),
    ("BUG_QAM256_SCALE",   "nr_qam_mapper.sv",     "nr_directed_phy_test", "Wrong normalization scale on 256-QAM amplitude"),
    ("BUG_DMRS_POS",       "nr_re_dmrs_mapper.sv", "nr_directed_phy_test", "DM-RS pilots shifted by +1 subcarrier bin"),
    ("BUG_IFFT_CONJ",      "nr_ifft_cp.sv",        "nr_directed_phy_test", "Negated twiddle imaginary part (FFT vs IFFT)"),
    ("BUG_IFFT_OVF_WRAP",  "nr_ifft_cp.sv",        "nr_cdv_closure_test",  "Wraparound instead of saturation on Q2.14 overflow"),
    ("BUG_CP_DROP1",       "nr_ifft_cp.sv",        "nr_directed_phy_test", "Dropped 1 Cyclic Prefix sample per symbol"),
    ("BUG_AXIS_STALL_DUP", "axis_skid_buf.sv",     "nr_directed_phy_test", "Skid valid kept sticky across downstream stall"),
    ("BUG_CSR_W1C_STICKY", "nr_axi4l_csr.sv",      "nr_ral_test",          "W1C write-1 ignored on IRQ_STAT register"),
]

METRICS = (
    "Assertions|Branches|Conditions|Covergroups|Covergroup Bins|"
    "Directives|Expressions|FSM States|FSM Transitions|Statements|Toggles"
)


def parse_rtl_summary(path: Path) -> tuple[dict[str, tuple[int, int, int, float]], float | None]:
    """Parse either 4-col (Bins Hits Misses Pct%) or 5-col (+Weight) vcover report."""
    metrics: dict[str, tuple[int, int, int, float]] = {}
    total_pct: float | None = None
    if not path.exists():
        return metrics, total_pct
    pat_5col = re.compile(rf"^\s*({METRICS})\s+(\d+)\s+(\d+|na)\s+(\d+|na)\s+\d+\s+([0-9.]+)%")
    pat_4col = re.compile(rf"^\s*({METRICS})\s+(\d+)\s+(\d+|na)\s+(\d+|na)\s+([0-9.]+)%")
    pat_tot = re.compile(r"Total [Cc]overage.*?:\s+([0-9.]+)%")
    for line in path.read_text(errors="replace").splitlines():
        m = pat_5col.match(line) or pat_4col.match(line)
        if m:
            name = m.group(1)
            bins = int(m.group(2))
            hits = 0 if m.group(3) == "na" else int(m.group(3))
            miss = 0 if m.group(4) == "na" else int(m.group(4))
            pct = float(m.group(5))
            metrics[name] = (bins, hits, miss, pct)
        mt = pat_tot.search(line)
        if mt:
            total_pct = float(mt.group(1))
    return metrics, total_pct


def parse_per_du(path: Path) -> list[tuple[str, dict[str, str]]]:
    """Parse vcover report -du=* -code bcefst per-module sections."""
    rows: list[tuple[str, dict[str, str]]] = []
    if not path.exists():
        return rows
    txt = path.read_text(errors="replace")
    cur_du: str | None = None
    cur_m: dict[str, str] = {}
    pat_row = re.compile(
        r"^\s*(Statements|Branches|Conditions|Expressions|FSM States|FSM Transitions|Toggles)\s+"
        r"(\d+)\s+(\d+)\s+(\d+)\s+([0-9.]+%)"
    )
    for line in txt.splitlines():
        if line.strip().startswith("=== Design Unit:"):
            if cur_du and cur_m:
                rows.append((cur_du, cur_m))
            cur_du = line.split(":", 1)[1].strip().replace("work.", "")
            cur_m = {}
        else:
            m = pat_row.match(line)
            if m and cur_du:
                cur_m[m.group(1)] = f"{m.group(5)} ({m.group(3)}/{m.group(2)})"
    if cur_du and cur_m:
        rows.append((cur_du, cur_m))
    return rows


def parse_exclusions(path: Path) -> list[tuple[str, str, str]]:
    """Extract documented waivers from sim/phase4_exclusions.do."""
    waivers: list[tuple[str, str, str]] = []
    if not path.exists():
        return waivers
    for line in path.read_text().splitlines():
        s = line.strip()
        if not s.startswith("coverage exclude"):
            continue
        m_du = re.search(r"-du\s+(?:work\.)?(\S+)", s)
        m_cmt = re.search(r'-comment\s+"([^"]+)"', s)
        if "-feccondrow" in s:
            m_t = re.search(r"-feccondrow\s+(\d+\s+\d+)", s)
            target = f"FEC cond line/row {m_t.group(1)}" if m_t else "FEC cond row"
        elif "-ftrans" in s:
            m_t = re.search(r"-ftrans\s+\S+\s+(\S+)", s)
            target = f"FSM trans {m_t.group(1)}" if m_t else "FSM transition"
        elif "-linerange" in s:
            m_t = re.search(r"-linerange\s+(\d+)", s)
            target = f"Branch line {m_t.group(1)}" if m_t else "Branch"
        else:
            target = "Item"
        du = m_du.group(1) if m_du else "-"
        cmt = m_cmt.group(1) if m_cmt else "-"
        waivers.append((du, target, cmt))
    return waivers


def parse_mutation_logs() -> tuple[list[dict[str, str]], int]:
    results = []
    caught = 0
    for bug, target, test, desc in MUTANTS:
        log_path = MUT_DIR / f"mut_{bug}.log"
        if not log_path.exists():
            results.append({"bug": bug, "target": target, "test": test, "status": "MISSING LOG", "uvm_err": "?", "sva_err": "0", "sig": "log not found"})
            continue
        txt = log_path.read_text(errors="replace")
        m_err = re.search(r"# UVM_ERROR :\s+(\d+)", txt)
        m_fat = re.search(r"# UVM_FATAL :\s+(\d+)", txt)
        uvm_err = int(m_err.group(1)) if m_err else 0
        uvm_fat = int(m_fat.group(1)) if m_fat else 0
        sva_lines = [l.strip() for l in txt.splitlines() if ("_SVA]" in l or "Assertion error" in l or "** Error:" in l)]
        uvm_lines = [l.strip() for l in txt.splitlines() if "UVM_ERROR" in l and "[UVM/REPORT/SERVER]" not in l and "UVM_ERROR :" not in l]
        detected = (uvm_err > 0) or (uvm_fat > 0) or (len(sva_lines) > 0)
        if detected:
            caught += 1
        sig = sva_lines[0] if sva_lines else (uvm_lines[0] if uvm_lines else "No failure signature")
        sig = re.sub(r"^# ", "", sig)[:110]
        results.append({
            "bug": bug,
            "target": target,
            "test": test,
            "desc": desc,
            "status": "CAUGHT" if detected else "MISSED",
            "uvm_err": str(uvm_err + uvm_fat),
            "sva_err": str(len(sva_lines)),
            "sig": sig,
        })
    return results, caught


def main() -> int:
    REP_DIR.mkdir(parents=True, exist_ok=True)
    raw_m, raw_tot = parse_rtl_summary(P4_DIR / "phase4_rtl_raw_summary.txt")
    rtl_m, rtl_tot = parse_rtl_summary(P4_DIR / "phase4_rtl_summary.txt")
    all_m, _ = parse_rtl_summary(P4_DIR / "phase4_all_summary.txt")
    du_rows = parse_per_du(P4_DIR / "phase4_rtl_code_cov.txt")
    waivers = parse_exclusions(EXCL_PATH)

    if rtl_m:
        md = [
            "# Phase 4 Coverage Closure Report (`nr_pdsch_tx_top`)",
            "",
            "> Merged 7-run QuestaSim 2024.1 UCDB (`build/questa/phase4/phase4_merged.ucdb` raw; `phase4_signedoff.ucdb` with `sim/phase4_exclusions.do` applied): `nr_ral_test`, `nr_directed_phy_test`, `nr_cdv_closure_test`, `nr_error_corner_test`, and 3 seeds `101/202/303` of `nr_rand_stress_test`.",
            "",
            "## 1. Aggregate RTL & Functional Closure Metrics (`u_dut`)",
            "",
            "| Metric Category | Raw Hit / Total | Raw (%) | Signed-Off Hit / Total | Signed-Off (%) |",
            "| :--- | :---: | :---: | :---: | :---: |",
        ]
        for k in ["Statements", "Branches", "Conditions", "Expressions", "FSM States", "FSM Transitions", "Toggles"]:
            if k in rtl_m:
                sb, sh, _, sp = rtl_m[k]
                if k in raw_m:
                    rb, rh, _, rp = raw_m[k]
                    md.append(f"| **{k}** | `{rh} / {rb}` | {rp:.2f}% | `{sh} / {sb}` | **{sp:.2f}%** |")
                else:
                    md.append(f"| **{k}** | - | - | `{sh} / {sb}` | **{sp:.2f}%** |")
        if rtl_tot is not None:
            raw_tot_s = f"{raw_tot:.2f}%" if raw_tot is not None else "-"
            md.append(f"| **Average `u_dut` RTL Coverage** | - | {raw_tot_s} | - | **{rtl_tot:.2f}%** |")
        if "Assertions" in all_m:
            b, h, _, p = all_m["Assertions"]
            md.append(f"| **SVA Assertions (All Bound Interfaces)** | `{h} / {b}` | {p:.2f}% | `{h} / {b}` | **{p:.2f}%** |")
        if "Covergroup Bins" in all_m:
            b, h, _, p = all_m["Covergroup Bins"]
            md.append(f"| **Functional Covergroup Bins (`cg_phy_slot`, `cg_csr_err`)** | `{h} / {b}` | {p:.2f}% | `{h} / {b}` | **{p:.2f}%** |")

        md += [
            "",
            "## 2. Per-Module RTL Code Coverage Breakdown (Signed-Off `u_dut` Design Units)",
            "",
            "| Design Unit | Statements | Branches | Conditions | Expressions | FSM (States / Trans) | Toggles |",
            "| :--- | :---: | :---: | :---: | :---: | :---: | :---: |",
        ]
        for du, m in du_rows:
            fsm = f"{m.get('FSM States', '-')} / {m.get('FSM Transitions', '-')}"
            md.append(
                f"| `{du}` | {m.get('Statements','-')} | {m.get('Branches','-')} | "
                f"{m.get('Conditions','-')} | {m.get('Expressions','-')} | {fsm} | {m.get('Toggles','-')} |"
            )

        if waivers:
            md += [
                "",
                "## 3. Documented Unreachable RTL Exclusions (`sim/phase4_exclusions.do`)",
                "",
                "| Design Unit | Excluded Object | Justification (`-reason EUR`) |",
                "| :--- | :--- | :--- |",
            ]
            for du, target, cmt in waivers:
                md.append(f"| `{du}` | `{target}` | {cmt} |")

        (REP_DIR / "coverage_closure.md").write_text("\n".join(md) + "\n")
        print(f"Wrote {REP_DIR / 'coverage_closure.md'}")

    mut_rows, caught = parse_mutation_logs()
    mut_md = [
        "# Phase 4 RTL Mutation Injection Audit Report",
        "",
        f"> **Detection Score: {caught} / {len(MUTANTS)} ({100.0 * caught / len(MUTANTS):.1f}%)** under QuestaSim 2024.1 UVM 1.2 + Bind SVA + C++17 DPI-C.",
        "",
        "| # | Mutation Macro | Target RTL Module | Targeted Test | UVM Errors | SVA Hits | Status | First Catch Signature |",
        "| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :--- |",
    ]
    for idx, r in enumerate(mut_rows, 1):
        mut_md.append(
            f"| {idx} | `{r['bug']}` | `{r['target']}` | `{r['test']}` | {r['uvm_err']} | {r['sva_err']} | **{r['status']}** | `{r['sig']}` |"
        )
    (REP_DIR / "mutation_audit.md").write_text("\n".join(mut_md) + "\n")
    print(f"Wrote {REP_DIR / 'mutation_audit.md'} (Caught {caught}/{len(MUTANTS)})")

    if rtl_m:
        stmt_p = rtl_m.get("Statements", (0, 0, 0, 0.0))[3]
        br_p = rtl_m.get("Branches", (0, 0, 0, 0.0))[3]
        cond_p = rtl_m.get("Conditions", (0, 0, 0, 0.0))[3]
        fsm_s_p = rtl_m.get("FSM States", (0, 0, 0, 0.0))[3]
        fsm_t_p = rtl_m.get("FSM Transitions", (0, 0, 0, 0.0))[3]
        tog_p = rtl_m.get("Toggles", (0, 0, 0, 0.0))[3]
        fc_p = all_m.get("Covergroup Bins", (0, 0, 0, 0.0))[3]
        tot_s = f"{rtl_tot:.2f}%" if rtl_tot is not None else "n/a"
        print(
            f"Signed-off u_dut Total={tot_s} Stmt={stmt_p:.2f}% Br={br_p:.2f}% Cond={cond_p:.2f}% "
            f"FSM_S={fsm_s_p:.2f}% FSM_T={fsm_t_p:.2f}% Tog={tog_p:.2f}% Functional={fc_p:.2f}%"
        )
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
