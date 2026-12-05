// ============================================================================
// File: tb/sva/nr_sva_bind.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: SystemVerilog bind declarations attaching protocol and PHY
//              SVA checkers non-intrusively to nr_pdsch_tx_top.
// ============================================================================
module nr_sva_bind;
bind nr_pdsch_tx_top axi4l_sva u_axi4l_sva (
    .clk     (clk),
    .rst_n   (rst_n),
    .awaddr  (s_axil_awaddr),
    .awvalid (s_axil_awvalid),
    .awready (s_axil_awready),
    .wdata   (s_axil_wdata),
    .wstrb   (s_axil_wstrb),
    .wvalid  (s_axil_wvalid),
    .wready  (s_axil_wready),
    .bresp   (s_axil_bresp),
    .bvalid  (s_axil_bvalid),
    .bready  (s_axil_bready),
    .araddr  (s_axil_araddr),
    .arvalid (s_axil_arvalid),
    .arready (s_axil_arready),
    .rdata   (s_axil_rdata),
    .rresp   (s_axil_rresp),
    .rvalid  (s_axil_rvalid),
    .rready  (s_axil_rready)
);

bind nr_pdsch_tx_top axis_sva #(.DATA_W(32), .USER_W(8), .KEEP_W(4)) u_axis_tb_sva (
    .clk     (clk),
    .rst_n   (rst_n),
    .clear_i (1'b0),
    .tvalid  (s_axis_tb_tvalid),
    .tready  (s_axis_tb_tready),
    .tdata   (s_axis_tb_tdata),
    .tkeep   (s_axis_tb_tkeep),
    .tuser   (8'd0),
    .tlast   (s_axis_tb_tlast)
);

bind nr_pdsch_tx_top axis_sva #(.DATA_W(32), .USER_W(8), .KEEP_W(4)) u_axis_iq_sva (
    .clk     (clk),
    .rst_n   (rst_n),
    .clear_i (soft_rst_pulse),
    .tvalid  (m_axis_iq_tvalid),
    .tready  (m_axis_iq_tready),
    .tdata   (m_axis_iq_tdata),
    .tkeep   (4'hF),
    .tuser   (m_axis_iq_tuser),
    .tlast   (m_axis_iq_tlast)
);

bind nr_pdsch_tx_top nr_phy_sva u_nr_phy_sva (
    .clk              (clk),
    .rst_n            (rst_n),
    .start_slot_pulse (start_slot_pulse),
    .soft_rst_pulse   (soft_rst_pulse),
    .slot_busy_q      (slot_busy_q),
    .slot_done_pulse  (slot_done_pulse),
    .loopback_bypass  (loopback_bypass),
    .dbg_tap_sel      (dbg_tap_sel),
    .fft_size         (fft_size),
    .cp_type          (cp_type),
    .num_syms         (num_syms),
    .m_axis_iq_tvalid (m_axis_iq_tvalid),
    .m_axis_iq_tready (m_axis_iq_tready),
    .m_axis_iq_tlast  (m_axis_iq_tlast),
    .m_axis_iq_tuser  (m_axis_iq_tuser),
    .irq_o            (irq_o)
);
endmodule
