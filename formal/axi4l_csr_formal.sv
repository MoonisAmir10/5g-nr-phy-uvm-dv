// ============================================================================
// File: formal/axi4l_csr_formal.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Formal verification harness for nr_axi4l_csr proving AXI4-Lite
//              channel stability, W1C IRQ_STAT clear semantics, config-error
//              gating on start_slot, and HW_VERSION readback.
// ============================================================================
module axi4l_csr_formal (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [7:0]  s_axil_awaddr,
    input  logic        s_axil_awvalid,
    input  logic [31:0] s_axil_wdata,
    input  logic [3:0]  s_axil_wstrb,
    input  logic        s_axil_wvalid,
    input  logic        s_axil_bready,
    input  logic [7:0]  s_axil_araddr,
    input  logic        s_axil_arvalid,
    input  logic        s_axil_rready,
    input  logic        busy_i,
    input  logic        crc_active_i,
    input  logic        ifft_active_i,
    input  logic [7:0]  cur_sym_i,
    input  logic [7:0]  fifo_lvl_i,
    input  logic        slot_done_pulse_i,
    input  logic        underflow_pulse_i,
    input  logic        overflow_pulse_i
);
    import nr_phy_pkg::*;

    logic        s_axil_awready;
    logic        s_axil_wready;
    logic [1:0]  s_axil_bresp;
    logic        s_axil_bvalid;
    logic        s_axil_arready;
    logic [31:0] s_axil_rdata;
    logic [1:0]  s_axil_rresp;
    logic        s_axil_rvalid;

    logic        en_o;
    logic        soft_rst_pulse_o;
    logic        start_slot_pulse_o;
    logic [2:0]  dbg_tap_sel_o;
    logic        loopback_bypass_o;
    logic [1:0]  mod_order_o;
    logic [1:0]  fft_size_o;
    logic        cp_type_o;
    logic        crc_type_o;
    logic        crc_bypass_o;
    logic        scram_en_o;
    logic [11:0] tb_len_bytes_o;
    logic [15:0] rnti_o;
    logic [9:0]  n_id_o;
    logic        cw_idx_o;
    logic        scram_reinit_sym_o;
    logic [7:0]  start_rb_o;
    logic [7:0]  num_rb_o;
    logic [7:0]  num_syms_o;
    logic [7:0]  dmrs_sym_mask_o;
    logic        irq_o;

    nr_axi4l_csr u_dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .s_axil_awaddr     (s_axil_awaddr),
        .s_axil_awvalid    (s_axil_awvalid),
        .s_axil_awready    (s_axil_awready),
        .s_axil_wdata      (s_axil_wdata),
        .s_axil_wstrb      (s_axil_wstrb),
        .s_axil_wvalid     (s_axil_wvalid),
        .s_axil_wready     (s_axil_wready),
        .s_axil_bresp      (s_axil_bresp),
        .s_axil_bvalid     (s_axil_bvalid),
        .s_axil_bready     (s_axil_bready),
        .s_axil_araddr     (s_axil_araddr),
        .s_axil_arvalid    (s_axil_arvalid),
        .s_axil_arready    (s_axil_arready),
        .s_axil_rdata      (s_axil_rdata),
        .s_axil_rresp      (s_axil_rresp),
        .s_axil_rvalid     (s_axil_rvalid),
        .s_axil_rready     (s_axil_rready),
        .en_o              (en_o),
        .soft_rst_pulse_o  (soft_rst_pulse_o),
        .start_slot_pulse_o(start_slot_pulse_o),
        .dbg_tap_sel_o     (dbg_tap_sel_o),
        .loopback_bypass_o (loopback_bypass_o),
        .mod_order_o       (mod_order_o),
        .fft_size_o        (fft_size_o),
        .cp_type_o         (cp_type_o),
        .crc_type_o        (crc_type_o),
        .crc_bypass_o      (crc_bypass_o),
        .scram_en_o        (scram_en_o),
        .tb_len_bytes_o    (tb_len_bytes_o),
        .rnti_o            (rnti_o),
        .n_id_o            (n_id_o),
        .cw_idx_o          (cw_idx_o),
        .scram_reinit_sym_o(scram_reinit_sym_o),
        .start_rb_o        (start_rb_o),
        .num_rb_o          (num_rb_o),
        .num_syms_o        (num_syms_o),
        .dmrs_sym_mask_o   (dmrs_sym_mask_o),
        .busy_i            (busy_i),
        .crc_active_i      (crc_active_i),
        .ifft_active_i     (ifft_active_i),
        .cur_sym_i         (cur_sym_i),
        .fifo_lvl_i        (fifo_lvl_i),
        .slot_done_pulse_i (slot_done_pulse_i),
        .underflow_pulse_i (underflow_pulse_i),
        .overflow_pulse_i  (overflow_pulse_i),
        .irq_o             (irq_o)
    );

    logic f_past_valid;
    initial f_past_valid = 1'b0;

    always_ff @(posedge clk) begin
        f_past_valid <= 1'b1;
    end

    // Reset & AXI4-Lite master assumptions
    always_comb begin
        if (!f_past_valid) begin
            assume (!rst_n);
        end else begin
            assume (rst_n);
        end
    end

    always_ff @(posedge clk) begin
        if (f_past_valid && $past(rst_n)) begin
            if ($past(s_axil_awvalid && !s_axil_awready)) begin
                assume (s_axil_awvalid);
                assume (s_axil_awaddr == $past(s_axil_awaddr));
            end
            if ($past(s_axil_wvalid && !s_axil_wready)) begin
                assume (s_axil_wvalid);
                assume (s_axil_wdata == $past(s_axil_wdata));
                assume (s_axil_wstrb == $past(s_axil_wstrb));
            end
            if ($past(s_axil_arvalid && !s_axil_arready)) begin
                assume (s_axil_arvalid);
                assume (s_axil_araddr == $past(s_axil_araddr));
            end
        end
    end

    logic wr_ctrl_en_next;
    assign wr_ctrl_en_next = u_dut.wr_ctrl && u_dut.ctrl_wr_merged[0];

    // Assertions on AXI4-Lite responses & CSR invariants
    always_ff @(posedge clk) begin
        if (f_past_valid && $past(rst_n)) begin
            // Response channel stability
            if ($past(s_axil_bvalid && !s_axil_bready)) begin
                assert (s_axil_bvalid);
                assert (s_axil_bresp == $past(s_axil_bresp));
            end
            if ($past(s_axil_rvalid && !s_axil_rready)) begin
                assert (s_axil_rvalid);
                assert (s_axil_rdata == $past(s_axil_rdata));
                assert (s_axil_rresp == $past(s_axil_rresp));
            end

            // Only OKAY (2'b00) or SLVERR (2'b10) responses allowed; unmapped > 0x28 gives SLVERR
            if (s_axil_bvalid) assert (s_axil_bresp inside {2'b00, 2'b10});
            if (s_axil_rvalid) assert (s_axil_rresp inside {2'b00, 2'b10});
            if ($past(u_dut.wr_fire)) begin
                assert (s_axil_bvalid);
                assert (s_axil_bresp == ($past(u_dut.aw_eff_addr[7:2] > 6'h0A) ? 2'b10 : 2'b00));
            end
            if ($past(s_axil_arvalid && s_axil_arready)) begin
                assert (s_axil_rvalid);
                assert (s_axil_rresp == ($past(s_axil_araddr[7:2] > 6'h0A) ? 2'b10 : 2'b00));
            end

            // VERSION register immutable
            if ($past(s_axil_arvalid && s_axil_arready && (s_axil_araddr[7:2] == 6'h0A))) begin
                assert (s_axil_rvalid);
                assert (s_axil_rdata == HW_VERSION);
            end

            // Cannot fire start_slot while busy, or when config is invalid outside loopback
            if (start_slot_pulse_o) begin
                assert (!$past(busy_i));
                assert ($past(en_o) || $past(wr_ctrl_en_next));
            end
            if (start_slot_pulse_o && !loopback_bypass_o) begin
                assert ($past(u_dut.cfg_err_now == 4'b0000));
            end

            // W1C invariant on IRQ_STAT (addr 0x18 == 6'h06): written 1 clears bit unless HW pulse set it
            if ($past(u_dut.wr_fire && (u_dut.aw_eff_addr[7:2] == 6'h06) && u_dut.w_eff_strb[0])) begin
                if ($past(u_dut.w_eff_data[0] && !slot_done_pulse_i)) assert (!u_dut.irq_stat_q[0]);
                if ($past(u_dut.w_eff_data[1] && !u_dut.cfg_err_pulse)) assert (!u_dut.irq_stat_q[1]);
                if ($past(u_dut.w_eff_data[2] && !underflow_pulse_i)) assert (!u_dut.irq_stat_q[2]);
                if ($past(u_dut.w_eff_data[3] && !overflow_pulse_i))  assert (!u_dut.irq_stat_q[3]);
            end

            // IRQ line matches masked status
            assert (irq_o == |(u_dut.irq_stat_q & u_dut.irq_en_q));
        end
    end

endmodule
