// ============================================================================
// File: tb/sva/axis_sva.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Bind-attached AXI4-Stream protocol assertions checking hold
//              stability on stall (TVALID && !TREADY) and X/Z hygiene.
// ============================================================================
module axis_sva #(
    parameter int DATA_W = 32,
    parameter int USER_W = 8,
    parameter int KEEP_W = 4
) (
    input logic              clk,
    input logic              rst_n,
    input logic              clear_i,
    input logic              tvalid,
    input logic              tready,
    input logic [DATA_W-1:0] tdata,
    input logic [KEEP_W-1:0] tkeep,
    input logic [USER_W-1:0] tuser,
    input logic              tlast
);

    property p_axis_hold_on_stall;
        @(posedge clk) disable iff (!rst_n)
        (tvalid && !tready && !clear_i) |=> (clear_i || (tvalid && $stable(tdata) && $stable(tkeep) && $stable(tuser) && $stable(tlast)));
    endproperty

    property p_axis_no_xz_ctrl;
        @(posedge clk) disable iff (!rst_n)
        (!$isunknown(tvalid) && !$isunknown(tready));
    endproperty

    property p_axis_no_xz_payload;
        @(posedge clk) disable iff (!rst_n)
        tvalid |-> (!$isunknown(tlast) && !$isunknown(tkeep) && !$isunknown(tuser) && !$isunknown(tdata));
    endproperty

    a_axis_hold_on_stall: assert property (p_axis_hold_on_stall)
        else $error("[AXIS_SVA] AXI4-Stream signals mutated during stall (tvalid && !tready)");
    a_axis_no_xz_ctrl:    assert property (p_axis_no_xz_ctrl)
        else $error("[AXIS_SVA] Unknown X/Z on AXI4-Stream valid/ready");
    a_axis_no_xz_pay:     assert property (p_axis_no_xz_payload)
        else $error("[AXIS_SVA] Unknown X/Z on active AXI4-Stream payload/sideband");

    c_axis_stall: cover property (@(posedge clk) disable iff (!rst_n) (tvalid && !tready && !clear_i) ##[1:4] (tvalid && tready && !clear_i));
    c_axis_tlast: cover property (@(posedge clk) disable iff (!rst_n) tvalid && tready && tlast && !clear_i);

endmodule
