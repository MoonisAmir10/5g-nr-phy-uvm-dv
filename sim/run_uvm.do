onerror {quit -code 1}

if {[file exists work]} {
    vdel -all -lib work
}
vlib work

set vlog_extra ""
if {[info exists env(VLOG_EXTRA)] && $env(VLOG_EXTRA) ne ""} {
    set vlog_extra $env(VLOG_EXTRA)
}

set uvm_test "nr_directed_phy_test"
if {[info exists env(UVM_TEST)] && $env(UVM_TEST) ne ""} {
    set uvm_test $env(UVM_TEST)
}

set sv_seed "101"
if {[info exists env(SV_SEED)] && $env(SV_SEED) ne ""} {
    set sv_seed $env(SV_SEED)
}

set run_tag $uvm_test
if {[info exists env(RUN_NAME)] && $env(RUN_NAME) ne ""} {
    set run_tag $env(RUN_NAME)
}

set vsim_extra ""
if {[info exists env(VSIM_EXTRA)] && $env(VSIM_EXTRA) ne ""} {
    set vsim_extra $env(VSIM_EXTRA)
}

# Compile RTL with code coverage enabled (+cover=bcefst)
eval vlog -sv -timescale 1ns/1ps +cover=bcefst $vlog_extra \
    src/rtl/pkg/nr_phy_pkg.sv \
    src/rtl/common/axis_skid_buf.sv \
    src/rtl/csr/nr_axi4l_csr.sv \
    src/rtl/phy/nr_crc_gen.sv \
    src/rtl/phy/nr_gold_scrambler.sv \
    src/rtl/phy/nr_qam_mapper.sv \
    src/rtl/phy/nr_re_dmrs_mapper.sv \
    src/rtl/phy/nr_ifft_cp.sv \
    src/rtl/top/nr_pdsch_tx_top.sv

# Compile Bind SVAs & UVM Interfaces
vlog -sv -timescale 1ns/1ps \
    src/tb/sva/axi4l_sva.sv \
    src/tb/sva/axis_sva.sv \
    src/tb/sva/nr_phy_sva.sv \
    src/tb/sva/nr_sva_bind.sv \
    src/tb/uvm/if/axi4l_if.sv \
    src/tb/uvm/if/axis_if.sv \
    src/tb/uvm/if/nr_misc_if.sv

# Compile UVM 1.2 Agents, RAL, Env, Tests & Top TB
vlog -sv -timescale 1ns/1ps -L C:/questasim64_2024.1/uvm-1.2 \
    +incdir+C:/questasim64_2024.1/verilog_src/uvm-1.2/src \
    +incdir+src/tb/uvm/agents/axi4l_agent \
    +incdir+src/tb/uvm/agents/axis_agent \
    +incdir+src/tb/uvm/ral \
    +incdir+src/tb/uvm/env \
    +incdir+src/tb/uvm/seq \
    +incdir+src/tb/uvm/tests \
    src/tb/uvm/agents/axi4l_agent/axi4l_pkg.sv \
    src/tb/uvm/agents/axis_agent/axis_pkg.sv \
    src/tb/uvm/ral/nr_ral_pkg.sv \
    src/tb/uvm/env/nr_env_pkg.sv \
    src/tb/uvm/tests/nr_test_pkg.sv \
    src/tb/uvm/tb_nr_pdsch_uvm_top.sv

vopt +acc -L C:/questasim64_2024.1/uvm-1.2 work.tb_nr_pdsch_uvm_top -o tb_nr_pdsch_uvm_opt

eval vsim -c -coverage -L C:/questasim64_2024.1/uvm-1.2 -sv_lib build/nr_dpi \
    -sv_seed $sv_seed tb_nr_pdsch_uvm_opt +UVM_TESTNAME=$uvm_test +UVM_NO_RELNOTES $vsim_extra

onfinish stop
run -all

coverage save reports/${run_tag}.ucdb
coverage report -code bcefst -detail -output reports/${run_tag}_code_cov.txt
coverage report -cvg -detail -output reports/${run_tag}_func_cov.txt
vcover report -summary reports/${run_tag}.ucdb -output reports/${run_tag}_cov_summary.txt
