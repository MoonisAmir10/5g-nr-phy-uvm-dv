// ============================================================================
// File: tb/uvm/tb_nr_pdsch_uvm_top.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Top-level SystemVerilog UVM testbench instantiating interfaces,
//              nr_pdsch_tx_top DUT, bound SVAs, and UVM configuration DB.
// ============================================================================
`timescale 1ns/1ps

module tb_nr_pdsch_uvm_top;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import nr_test_pkg::*;

    logic clk;
    logic rst_n;
    logic irq_o;

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial begin
        rst_n = 1'b0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
    end

    axi4l_if                 u_axil_if (clk, rst_n);
    axis_if #(32, 8, 4)      u_tb_if   (clk, rst_n);
    axis_if #(32, 8, 4)      u_iq_if   (clk, rst_n);
    nr_misc_if               u_misc_if (clk, rst_n, irq_o);

    // Unused master sideband signals on TX interface default cleanly
    assign u_iq_if.tkeep = 4'hF;

    nr_sva_bind u_sva_bind();

    nr_pdsch_tx_top u_dut (
        .clk              (clk),
        .rst_n            (rst_n),
        .s_axil_awaddr    (u_axil_if.awaddr),
        .s_axil_awvalid   (u_axil_if.awvalid),
        .s_axil_awready   (u_axil_if.awready),
        .s_axil_wdata     (u_axil_if.wdata),
        .s_axil_wstrb     (u_axil_if.wstrb),
        .s_axil_wvalid    (u_axil_if.wvalid),
        .s_axil_wready    (u_axil_if.wready),
        .s_axil_bresp     (u_axil_if.bresp),
        .s_axil_bvalid    (u_axil_if.bvalid),
        .s_axil_bready    (u_axil_if.bready),
        .s_axil_araddr    (u_axil_if.araddr),
        .s_axil_arvalid   (u_axil_if.arvalid),
        .s_axil_arready   (u_axil_if.arready),
        .s_axil_rdata     (u_axil_if.rdata),
        .s_axil_rresp     (u_axil_if.rresp),
        .s_axil_rvalid    (u_axil_if.rvalid),
        .s_axil_rready    (u_axil_if.rready),
        .s_axis_tb_tdata  (u_tb_if.tdata),
        .s_axis_tb_tkeep  (u_tb_if.tkeep),
        .s_axis_tb_tvalid (u_tb_if.tvalid),
        .s_axis_tb_tready (u_tb_if.tready),
        .s_axis_tb_tlast  (u_tb_if.tlast),
        .m_axis_iq_tdata  (u_iq_if.tdata),
        .m_axis_iq_tuser  (u_iq_if.tuser),
        .m_axis_iq_tvalid (u_iq_if.tvalid),
        .m_axis_iq_tready (u_iq_if.tready),
        .m_axis_iq_tlast  (u_iq_if.tlast),
        .irq_o            (irq_o)
    );

    initial begin
        uvm_config_db #(virtual axi4l_if.DRV)::set(null, "uvm_test_top.env.axil_agt*", "vif", u_axil_if.DRV);
        uvm_config_db #(virtual axi4l_if.MON)::set(null, "uvm_test_top.env.axil_agt*", "vif", u_axil_if.MON);
        uvm_config_db #(virtual axis_if #(32,8,4).MST)::set(null, "uvm_test_top.env.tx_agt*", "mst_vif", u_tb_if.MST);
        uvm_config_db #(virtual axis_if #(32,8,4).MON)::set(null, "uvm_test_top.env.tx_agt*", "mon_vif", u_tb_if.MON);
        uvm_config_db #(virtual axis_if #(32,8,4).SLV)::set(null, "uvm_test_top.env.rx_agt*", "slv_vif", u_iq_if.SLV);
        uvm_config_db #(virtual axis_if #(32,8,4).MON)::set(null, "uvm_test_top.env.rx_agt*", "mon_vif", u_iq_if.MON);
        uvm_config_db #(virtual nr_misc_if)::set(null, "uvm_test_top.env*", "misc_vif", u_misc_if);
        run_test();
    end
endmodule
