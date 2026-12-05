EDA_BIN   := /home/moonis/auto_job_seeker/.eda_tools/envs/dft/bin
VERILATOR := $(EDA_BIN)/verilator
YOSYS     := $(EDA_BIN)/yosys
SBY       := $(EDA_BIN)/yowasp-sby
PYTHON    := $(EDA_BIN)/python3
PYTEST    := $(EDA_BIN)/pytest
CXX       := /usr/bin/g++

BUILD_DIR := build
V_LINT    := --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME
V_BUILD   := --binary --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME --timescale 1ns/1ps -j 4
CXX_FLAGS := -std=c++17 -O2 -Wall -Wextra -Werror -Icmodel/include

CMODEL_SRCS := cmodel/src/nr_crc.cpp cmodel/src/nr_scrambler.cpp cmodel/src/nr_modulator.cpp \
               cmodel/src/nr_re_mapper.cpp cmodel/src/nr_ifft_cp.cpp cmodel/src/nr_rx_analyzer.cpp \
               cmodel/src/nr_dpi.cpp

RTL_SRCS    := rtl/pkg/nr_phy_pkg.sv rtl/common/axis_skid_buf.sv rtl/csr/nr_axi4l_csr.sv \
               rtl/phy/nr_crc_gen.sv rtl/phy/nr_gold_scrambler.sv rtl/phy/nr_qam_mapper.sv \
               rtl/phy/nr_re_dmrs_mapper.sv rtl/phy/nr_ifft_cp.sv rtl/top/nr_pdsch_tx_top.sv

.PHONY: all clean smoke-wsl smoke-questa phase0 cmodel test-cmodel smoke-questa-cmodel phase1 \
        lint-rtl synth-rtl formal-rtl test-rtl-verilator phase2 \
        uvm-ral uvm-directed uvm-rand uvm-err phase3 \
        uvm-cdv phase4-cdv phase4-mut phase4 phase5 ppa-snapshot plots phase6

all: phase0 phase1 phase2 phase3 phase4 phase5 phase6

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

# ----------------------------------------------------------------------------
# Phase 0: Toolchain Bridge Smoke Verification (WSL Verilator + Windows Questa)
# ----------------------------------------------------------------------------
smoke-wsl: $(BUILD_DIR)
	PATH=$(EDA_BIN):/usr/bin:/bin $(VERILATOR) $(V_LINT) --top-module smoke_dut tb/smoke/smoke_dut.sv
	PATH=$(EDA_BIN):/usr/bin:/bin $(YOSYS) -q -p "read_verilog -sv tb/smoke/smoke_dut.sv; synth -top smoke_dut; check -assert"
	PATH=$(EDA_BIN):/usr/bin:/bin $(VERILATOR) $(V_BUILD) --Mdir $(BUILD_DIR)/obj_smoke --top-module tb_smoke_verilator tb/smoke/smoke_dut.sv tb/smoke/tb_smoke_verilator.sv tb/smoke/smoke_dpi.cpp -o Vtb_smoke
	$(BUILD_DIR)/obj_smoke/Vtb_smoke

smoke-questa: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name smoke --do sim/smoke.do --dpi-lib smoke_dpi --dpi-src tb/smoke/smoke_dpi.cpp

phase0: smoke-wsl smoke-questa
	@echo "============================================================"
	@echo "  5G NR PHY UVM DV Phase 0 Gate: ALL CHECKS PASSED"
	@echo "============================================================"

# ----------------------------------------------------------------------------
# Phase 1: C++17 3GPP Reference Model, AWGN/EVM/BER & numpy Cross-Validation
# ----------------------------------------------------------------------------
cmodel: $(BUILD_DIR)
	$(CXX) $(CXX_FLAGS) $(CMODEL_SRCS) cmodel/tests/test_cmodel.cpp -o $(BUILD_DIR)/test_cmodel
	$(CXX) $(CXX_FLAGS) -fPIC -shared $(CMODEL_SRCS) -o $(BUILD_DIR)/libnr_dpi.so

test-cmodel: cmodel
	./$(BUILD_DIR)/test_cmodel
	PATH=$(EDA_BIN):/usr/bin:/bin $(PYTHON) scripts/gen_3gpp_vectors.py
	PATH=$(EDA_BIN):/usr/bin:/bin $(PYTEST) -v tests/test_cmodel_3gpp.py

smoke-questa-cmodel: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name cmodel_dpi_smoke --do sim/cmodel_dpi_smoke.do --dpi-lib nr_dpi --dpi-src $(CMODEL_SRCS)

phase1: test-cmodel smoke-questa-cmodel
	@echo "============================================================"
	@echo "  5G NR PHY UVM DV Phase 1 Gate: ALL CHECKS PASSED"
	@echo "============================================================"

# ----------------------------------------------------------------------------
# Phase 2: Synthesizable RTL, SymbiYosys Formal & Verilator DPI-C Co-Sim
# ----------------------------------------------------------------------------
lint-rtl: $(BUILD_DIR)
	PATH=$(EDA_BIN):/usr/bin:/bin $(VERILATOR) $(V_LINT) --top-module nr_pdsch_tx_top $(RTL_SRCS)

synth-rtl: $(BUILD_DIR)
	PATH=$(EDA_BIN):/usr/bin:/bin $(YOSYS) -q -p "read_slang --top nr_pdsch_tx_top $(RTL_SRCS); hierarchy -check -top nr_pdsch_tx_top; proc; opt; fsm; opt; memory -nomap; opt; check -assert; stat"

formal-rtl: $(BUILD_DIR)
	PATH=$(EDA_BIN):/usr/bin:/bin $(SBY) -f -d $(BUILD_DIR)/formal_axis_skid formal/axis_skid.sby
	PATH=$(EDA_BIN):/usr/bin:/bin $(SBY) -f -d $(BUILD_DIR)/formal_axi4l_csr formal/axi4l_csr.sby

test-rtl-verilator: $(BUILD_DIR)
	PATH=$(EDA_BIN):/usr/bin:/bin $(VERILATOR) $(V_BUILD) -CFLAGS "-std=c++17 -O2 -I$(CURDIR)/cmodel/include" \
		--Mdir $(BUILD_DIR)/obj_nr_pdsch --top-module tb_nr_pdsch_dpi $(RTL_SRCS) tb/verilator/tb_nr_pdsch_dpi.sv $(CMODEL_SRCS) -o Vtb_nr_pdsch_dpi
	./$(BUILD_DIR)/obj_nr_pdsch/Vtb_nr_pdsch_dpi

phase2: lint-rtl synth-rtl formal-rtl test-rtl-verilator
	@echo "============================================================"
	@echo "  5G NR PHY UVM DV Phase 2 Gate: ALL CHECKS PASSED"
	@echo "============================================================"

# ----------------------------------------------------------------------------
# Phase 3: Multi-Agent UVM 1.2 + RAL + SVA + DPI-C Suite (Windows QuestaSim)
# ----------------------------------------------------------------------------
uvm-ral: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name uvm_ral --do sim/run_uvm.do --test nr_ral_test --seed 101 --dpi-lib nr_dpi --dpi-src $(CMODEL_SRCS)

uvm-directed: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name uvm_directed --do sim/run_uvm.do --test nr_directed_phy_test --seed 101 --dpi-lib nr_dpi --dpi-src $(CMODEL_SRCS)

uvm-rand: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name uvm_rand --do sim/run_uvm.do --test nr_rand_stress_test --seed 101 --dpi-lib nr_dpi --dpi-src $(CMODEL_SRCS)

uvm-err: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name uvm_err --do sim/run_uvm.do --test nr_error_corner_test --seed 101 --dpi-lib nr_dpi --dpi-src $(CMODEL_SRCS)

phase3: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name phase3 --do sim/run_phase3_suite.do --dpi-lib nr_dpi --dpi-src $(CMODEL_SRCS)
	@echo "============================================================"
	@echo "  5G NR PHY UVM DV Phase 3 Gate: ALL UVM TESTS PASSED"
	@echo "============================================================"

# ----------------------------------------------------------------------------
# Phase 4: Multi-Seed CDV Closure & 10-Mutation RTL Bug-Injection Audit
# ----------------------------------------------------------------------------
uvm-cdv: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name uvm_cdv --do sim/run_uvm.do --test nr_cdv_closure_test --seed 101 --dpi-lib nr_dpi --dpi-src $(CMODEL_SRCS)

phase4-cdv: $(BUILD_DIR)
	./scripts/run_questa_wsl.sh --run-name phase4 --do sim/run_phase4_cdv.do --dpi-lib nr_dpi --dpi-src $(CMODEL_SRCS)

phase4-mut: $(BUILD_DIR)
	./scripts/run_mutation_audit.sh

phase4: phase4-cdv phase4-mut
	PATH=$(EDA_BIN):/usr/bin:/bin $(PYTHON) scripts/parse_phase4_reports.py
	@echo "============================================================"
	@echo "  5G NR PHY UVM DV Phase 4 Gate: CDV + 10/10 MUTATIONS PASS"
	@echo "============================================================"

# ----------------------------------------------------------------------------
# Phase 5: Python Regression Collector, AI Failure Triage & Stdio MCP Server
# ----------------------------------------------------------------------------
phase5:
	PATH=$(EDA_BIN):/usr/bin:/bin $(PYTHON) scripts/run_regression.py --mode collect --output reports/regression_summary.json
	PATH=$(EDA_BIN):/usr/bin:/bin $(PYTHON) scripts/dv_ai_triage.py --output-md reports/triage_report.md --output-json reports/triage_summary.json
	PATH=$(EDA_BIN):/usr/bin:/bin $(PYTEST) -v tests/test_triage_mcp.py
	@echo "============================================================"
	@echo "  5G NR PHY UVM DV Phase 5 Gate: REGRESSION + TRIAGE + MCP PASS"
	@echo "============================================================"

# ----------------------------------------------------------------------------
# Phase 6: Synthesis PPA Reference Snapshot & RF/DSP + DV Closure Plots
# ----------------------------------------------------------------------------
ppa-snapshot: $(BUILD_DIR)
	./flow/synth_ppa.sh
	PATH=$(EDA_BIN):/usr/bin:/bin $(PYTHON) flow/parse_ppa.py

plots: cmodel
	MPLCONFIGDIR=/tmp/mpl_cache PATH=$(EDA_BIN):/usr/bin:/bin $(PYTHON) scripts/plot_dv_results.py

phase6: ppa-snapshot plots
	@echo "============================================================"
	@echo "  5G NR PHY UVM DV Phase 6 Gate: PPA SNAPSHOT + PLOTS PASS"
	@echo "============================================================"

clean:
	rm -rf $(BUILD_DIR)
