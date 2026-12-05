// ============================================================================
// File: tb/uvm/if/axi4l_if.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: AXI4-Lite interface with synchronous clocking blocks and
//              modports for UVM driver and monitor.
// ============================================================================
interface axi4l_if (
    input logic clk,
    input logic rst_n
);
    logic [7:0]  awaddr;
    logic        awvalid;
    logic        awready;
    logic [31:0] wdata;
    logic [3:0]  wstrb;
    logic        wvalid;
    logic        wready;
    logic [1:0]  bresp;
    logic        bvalid;
    logic        bready;

    logic [7:0]  araddr;
    logic        arvalid;
    logic        arready;
    logic [31:0] rdata;
    logic [1:0]  rresp;
    logic        rvalid;
    logic        rready;

    clocking drv_cb @(posedge clk);
        default input #1step output #1ns;
        output awaddr, awvalid, wdata, wstrb, wvalid, bready;
        output araddr, arvalid, rready;
        input  awready, wready, bresp, bvalid;
        input  arready, rdata, rresp, rvalid;
    endclocking

    clocking mon_cb @(posedge clk);
        default input #1step;
        input awaddr, awvalid, awready;
        input wdata, wstrb, wvalid, wready;
        input bresp, bvalid, bready;
        input araddr, arvalid, arready;
        input rdata, rresp, rvalid, rready;
    endclocking

    modport DRV (clocking drv_cb, input clk, input rst_n);
    modport MON (clocking mon_cb, input clk, input rst_n);
endinterface
