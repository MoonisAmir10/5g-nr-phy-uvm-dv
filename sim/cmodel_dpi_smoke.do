onerror {quit -code 1}

if {[file exists work]} {
    vdel -all -lib work
}
vlib work

vlog -sv -L C:/questasim64_2024.1/uvm-1.2 +incdir+C:/questasim64_2024.1/verilog_src/uvm-1.2/src src/tb/smoke/tb_cmodel_dpi_uvm.sv
vopt +acc -L C:/questasim64_2024.1/uvm-1.2 work.tb_cmodel_dpi_uvm -o tb_cmodel_dpi_uvm_opt

vsim -c -L C:/questasim64_2024.1/uvm-1.2 -sv_lib build/nr_dpi tb_cmodel_dpi_uvm_opt +UVM_TESTNAME=cmodel_dpi_smoke_test +UVM_NO_RELNOTES

onfinish stop
run -all
