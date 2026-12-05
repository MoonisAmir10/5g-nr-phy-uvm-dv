onerror {quit -code 1}

if {[file exists work]} {
    vdel -all -lib work
}
vlib work

# Compile RTL with full code coverage (+cover=bcefst); keep TB/UVM classes uninstrumented
vlog -sv -timescale 1ns/1ps +cover=bcefst \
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

set runs {
    {nr_ral_test          101 ""}
    {nr_directed_phy_test 101 ""}
    {nr_cdv_closure_test  101 ""}
    {nr_error_corner_test 101 ""}
    {nr_rand_stress_test  101 "+NUM_SLOTS=20"}
    {nr_rand_stress_test  202 "+NUM_SLOTS=20"}
    {nr_rand_stress_test  303 "+NUM_SLOTS=20"}
}

set ucdb_list {}
foreach r $runs {
    set tname [lindex $r 0]
    set seed  [lindex $r 1]
    set plus  [lindex $r 2]
    set tag   "${tname}_s${seed}"
    echo "============================================================"
    echo "  Phase 4 CDV Run: $tag ($plus)"
    echo "============================================================"
    if {$plus ne ""} {
        vsim -c -coverage -L C:/questasim64_2024.1/uvm-1.2 -sv_lib build/nr_dpi \
            -sv_seed $seed tb_nr_pdsch_uvm_opt +UVM_TESTNAME=$tname $plus +UVM_NO_RELNOTES
    } else {
        vsim -c -coverage -L C:/questasim64_2024.1/uvm-1.2 -sv_lib build/nr_dpi \
            -sv_seed $seed tb_nr_pdsch_uvm_opt +UVM_TESTNAME=$tname +UVM_NO_RELNOTES
    }
    onfinish stop
    run -all
    coverage save reports/${tag}.ucdb
    lappend ucdb_list reports/${tag}.ucdb
    quit -sim
}

eval vcover merge reports/phase4_merged.ucdb $ucdb_list

# Preserve unexcluded raw RTL summary, then produce signed-off UCDB with documented exclusions
vcover report -instance=/tb_nr_pdsch_uvm_top/u_dut -recursive -code bcefst reports/phase4_merged.ucdb -output reports/phase4_rtl_raw_summary.txt

coverage open reports/phase4_merged.ucdb
do src/sim/phase4_exclusions.do
coverage save reports/phase4_signedoff.ucdb

vcover report -instance=/tb_nr_pdsch_uvm_top/u_dut -recursive -code bcefst reports/phase4_signedoff.ucdb -output reports/phase4_rtl_summary.txt
vcover report -du=* -code bcefst reports/phase4_signedoff.ucdb -output reports/phase4_rtl_code_cov.txt
vcover report -cvg -details reports/phase4_merged.ucdb -output reports/phase4_func_cov.txt
vcover report -assert -details reports/phase4_merged.ucdb -output reports/phase4_sva_cov.txt
vcover report -summary reports/phase4_merged.ucdb -output reports/phase4_all_summary.txt
