// ============================================================================
// File: tb/uvm/if/axis_if.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Parameterized AXI4-Stream interface supporting both active
//              master driving and reactive slave TREADY backpressure.
// ============================================================================
interface axis_if #(
    parameter int DATA_W = 32,
    parameter int USER_W = 8,
    parameter int KEEP_W = 4
) (
    input logic clk,
    input logic rst_n
);
    wire [DATA_W-1:0] tdata;
    wire [KEEP_W-1:0] tkeep;
    wire [USER_W-1:0] tuser;
    wire              tvalid;
    wire              tready;
    wire              tlast;

    clocking mst_cb @(posedge clk);
        default input #1step output #1ns;
        output tdata, tkeep, tuser, tvalid, tlast;
        input  tready;
    endclocking

    clocking slv_cb @(posedge clk);
        default input #1step output #1ns;
        output tready;
        input  tdata, tkeep, tuser, tvalid, tlast;
    endclocking

    clocking mon_cb @(posedge clk);
        default input #1step;
        input tdata, tkeep, tuser, tvalid, tready, tlast;
    endclocking

    modport MST (clocking mst_cb, input clk, input rst_n);
    modport SLV (clocking slv_cb, input clk, input rst_n);
    modport MON (clocking mon_cb, input clk, input rst_n);
endinterface
