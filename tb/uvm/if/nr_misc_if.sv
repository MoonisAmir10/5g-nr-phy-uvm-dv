// ============================================================================
// File: tb/uvm/if/nr_misc_if.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Sideband clock/reset/interrupt observation & wait interface.
// ============================================================================
interface nr_misc_if (
    input logic clk,
    input logic rst_n,
    input logic irq_o
);
    clocking mon_cb @(posedge clk);
        default input #1step;
        input rst_n, irq_o;
    endclocking
endinterface
