onerror {quit -code 1}

if {[file exists work]} {
    vdel -all -lib work
}
vlib work

vlog -sv +cover=bcefst -L C:/questasim64_2024.1/uvm-1.2 +incdir+C:/questasim64_2024.1/verilog_src/uvm-1.2/src src/tb/smoke/smoke_dut.sv src/tb/smoke/tb_smoke_uvm.sv
vopt +acc +cover=bcefst -L C:/questasim64_2024.1/uvm-1.2 work.tb_smoke_uvm -o tb_smoke_uvm_opt

vsim -c -coverage -L C:/questasim64_2024.1/uvm-1.2 -sv_lib build/smoke_dpi tb_smoke_uvm_opt +UVM_TESTNAME=smoke_uvm_test +UVM_NO_RELNOTES

onfinish stop
run -all

coverage save reports/smoke.ucdb
coverage report -code bcefst -detail -output reports/smoke_code_cov.txt
coverage report -cvg -detail -output reports/smoke_func_cov.txt
vcover report reports/smoke.ucdb -summary -output reports/smoke_cov_summary.txt
