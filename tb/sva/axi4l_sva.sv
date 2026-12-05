// ============================================================================
// File: tb/sva/axi4l_sva.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Bind-attached AXI4-Lite protocol assertions checking handshake
//              stability under backpressure, response encoding, and no X/Z.
// ============================================================================
module axi4l_sva (
    input logic        clk,
    input logic        rst_n,
    input logic [7:0]  awaddr,
    input logic        awvalid,
    input logic        awready,
    input logic [31:0] wdata,
    input logic [3:0]  wstrb,
    input logic        wvalid,
    input logic        wready,
    input logic [1:0]  bresp,
    input logic        bvalid,
    input logic        bready,
    input logic [7:0]  araddr,
    input logic        arvalid,
    input logic        arready,
    input logic [31:0] rdata,
    input logic [1:0]  rresp,
    input logic        rvalid,
    input logic        rready
);

    property p_aw_stable;
        @(posedge clk) disable iff (!rst_n)
        (awvalid && !awready) |=> (awvalid && $stable(awaddr));
    endproperty

    property p_w_stable;
        @(posedge clk) disable iff (!rst_n)
        (wvalid && !wready) |=> (wvalid && $stable(wdata) && $stable(wstrb));
    endproperty

    property p_b_stable;
        @(posedge clk) disable iff (!rst_n)
        (bvalid && !bready) |=> (bvalid && $stable(bresp));
    endproperty

    property p_ar_stable;
        @(posedge clk) disable iff (!rst_n)
        (arvalid && !arready) |=> (arvalid && $stable(araddr));
    endproperty

    property p_r_stable;
        @(posedge clk) disable iff (!rst_n)
        (rvalid && !rready) |=> (rvalid && $stable(rdata) && $stable(rresp));
    endproperty

    property p_bresp_valid;
        @(posedge clk) disable iff (!rst_n)
        bvalid |-> (bresp inside {2'b00, 2'b10});
    endproperty

    property p_rresp_valid;
        @(posedge clk) disable iff (!rst_n)
        rvalid |-> (rresp inside {2'b00, 2'b10}) && !$isunknown(rdata);
    endproperty

    property p_ctrl_no_xz;
        @(posedge clk) disable iff (!rst_n)
        !$isunknown({awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready});
    endproperty

    a_axil_aw_stable:  assert property (p_aw_stable)
        else $error("[AXI4L_SVA] AW channel changed while awready==0");
    a_axil_w_stable:   assert property (p_w_stable)
        else $error("[AXI4L_SVA] W channel changed while wready==0");
    a_axil_b_stable:   assert property (p_b_stable)
        else $error("[AXI4L_SVA] B channel changed while bready==0");
    a_axil_ar_stable:  assert property (p_ar_stable)
        else $error("[AXI4L_SVA] AR channel changed while arready==0");
    a_axil_r_stable:   assert property (p_r_stable)
        else $error("[AXI4L_SVA] R channel changed while rready==0");
    a_axil_bresp_ok:   assert property (p_bresp_valid)
        else $error("[AXI4L_SVA] Invalid BRESP=%b", bresp);
    a_axil_rresp_ok:   assert property (p_rresp_valid)
        else $error("[AXI4L_SVA] Invalid RRESP=%b or X on RDATA", rresp);
    a_axil_ctrl_known: assert property (p_ctrl_no_xz)
        else $error("[AXI4L_SVA] Unknown X/Z on AXI4-Lite valid/ready");

    c_axil_wr_slverr: cover property (@(posedge clk) disable iff (!rst_n) bvalid && bready && (bresp == 2'b10));
    c_axil_rd_slverr: cover property (@(posedge clk) disable iff (!rst_n) rvalid && rready && (rresp == 2'b10));

endmodule
