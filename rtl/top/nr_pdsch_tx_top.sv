// ============================================================================
// File: rtl/top/nr_pdsch_tx_top.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Top-level 5G NR PDSCH PHY baseband TX IP integrating AXI4-Lite
//              CSRs, AXI4-Stream 32->8 unpacker + UNDERFLOW/OVERFLOW monitors,
//              CRC-24A/16, Gold Scrambler, QAM Mapper, RE+DM-RS Mapper,
//              Radix-2 IFFT+CP, Debug Tap mux (0..4), and output skid buffer.
// ============================================================================
module nr_pdsch_tx_top (
    input  logic        clk,
    input  logic        rst_n,

    // AXI4-Lite Control/Status Register Interface
    input  logic [7:0]  s_axil_awaddr,
    input  logic        s_axil_awvalid,
    output logic        s_axil_awready,
    input  logic [31:0] s_axil_wdata,
    input  logic [3:0]  s_axil_wstrb,
    input  logic        s_axil_wvalid,
    output logic        s_axil_wready,
    output logic [1:0]  s_axil_bresp,
    output logic        s_axil_bvalid,
    input  logic        s_axil_bready,
    input  logic [7:0]  s_axil_araddr,
    input  logic        s_axil_arvalid,
    output logic        s_axil_arready,
    output logic [31:0] s_axil_rdata,
    output logic [1:0]  s_axil_rresp,
    output logic        s_axil_rvalid,
    input  logic        s_axil_rready,

    // AXI4-Stream Transport Block Input (32-bit LE packed)
    input  logic [31:0] s_axis_tb_tdata,
    input  logic [3:0]  s_axis_tb_tkeep,
    input  logic        s_axis_tb_tvalid,
    output logic        s_axis_tb_tready,
    input  logic        s_axis_tb_tlast,

    // AXI4-Stream Complex Baseband Output / Debug Tap ({im[15:0], re[15:0]})
    output logic [31:0] m_axis_iq_tdata,
    output logic [7:0]  m_axis_iq_tuser,
    output logic        m_axis_iq_tvalid,
    input  logic        m_axis_iq_tready,
    output logic        m_axis_iq_tlast,

    output logic        irq_o
);
    import nr_phy_pkg::*;

    // CSR decoded signals
    logic        csr_en;
    logic        soft_rst_pulse;
    logic        start_slot_pulse;
    logic [2:0]  dbg_tap_sel;
    logic        loopback_bypass;
    logic [1:0]  mod_order;
    logic [1:0]  fft_size;
    logic        cp_type;
    logic        crc_type;
    logic        crc_bypass;
    logic        scram_en;
    logic [11:0] tb_len_bytes;
    logic [15:0] rnti;
    logic [9:0]  n_id;
    logic        cw_idx;
    logic        scram_reinit_sym;
    logic [7:0]  start_rb;
    logic [7:0]  num_rb;
    logic [7:0]  num_syms;
    logic [7:0]  dmrs_sym_mask;

    // Slot execution & error state
    logic        slot_busy_q;
    logic        slot_done_pulse;
    logic        crc_active;
    logic        ifft_active;
    logic [7:0]  cur_sym;
    logic [1:0]  skid_level;
    logic        underflow_pulse_q;
    logic        overflow_pulse_q;

    // ------------------------------------------------------------------------
    // 1. AXI4-Lite CSR Block
    // ------------------------------------------------------------------------
    nr_axi4l_csr u_csr (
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
        .en_o              (csr_en),
        .soft_rst_pulse_o  (soft_rst_pulse),
        .start_slot_pulse_o(start_slot_pulse),
        .dbg_tap_sel_o     (dbg_tap_sel),
        .loopback_bypass_o (loopback_bypass),
        .mod_order_o       (mod_order),
        .fft_size_o        (fft_size),
        .cp_type_o         (cp_type),
        .crc_type_o        (crc_type),
        .crc_bypass_o      (crc_bypass),
        .scram_en_o        (scram_en),
        .tb_len_bytes_o    (tb_len_bytes),
        .rnti_o            (rnti),
        .n_id_o            (n_id),
        .cw_idx_o          (cw_idx),
        .scram_reinit_sym_o(scram_reinit_sym),
        .start_rb_o        (start_rb),
        .num_rb_o          (num_rb),
        .num_syms_o        (num_syms),
        .dmrs_sym_mask_o   (dmrs_sym_mask),
        .busy_i            (slot_busy_q),
        .crc_active_i      (crc_active),
        .ifft_active_i     (ifft_active),
        .cur_sym_i         (cur_sym),
        .fifo_lvl_i        ({6'd0, skid_level}),
        .slot_done_pulse_i (slot_done_pulse),
        .underflow_pulse_i (underflow_pulse_q),
        .overflow_pulse_i  (overflow_pulse_q),
        .irq_o             (irq_o)
    );

    // ------------------------------------------------------------------------
    // 2. 32->8 LE Transport Block Unpacker + Underflow/Overflow Detection
    // ------------------------------------------------------------------------
    logic        unp_word_valid_q;
    logic [31:0] unp_word_data_q;
    logic [3:0]  unp_word_keep_q;
    logic        unp_word_last_q;
    logic [1:0]  unp_lane_q;
    logic [11:0] unp_sent_bytes_q;
    logic        unp_eof_sent_q;

    logic        crc_in_valid;
    logic        crc_in_ready;
    logic [7:0]  crc_in_data;
    logic        crc_in_last;

    // Count active kept bytes in the incoming 32-bit word (starting from lane idx)
    function automatic logic [2:0] count_keep_from(input logic [3:0] k, input logic [1:0] start_l);
        logic [2:0] c;
        c = 3'd0;
        for (int i = 0; i < 4; i++) begin
            if ((i >= int'(start_l)) && k[i]) begin
                c = c + 3'd1;
            end
        end
        count_keep_from = c;
    endfunction

    // Find smallest kept lane >= start_l, or 4 if none
    function automatic logic [2:0] next_kept_lane(input logic [3:0] k, input logic [1:0] start_l);
        next_kept_lane = 3'd4;
        for (int i = 3; i >= 0; i--) begin
            if ((i >= 32'(start_l)) && k[i]) begin
                next_kept_lane = 3'(i);
            end
        end
    endfunction

    logic [2:0] cur_lane_w;
    logic [2:0] rem_kept_w;
    logic       is_last_kept_in_word_w;
    logic       is_tb_final_byte_w;

    assign cur_lane_w = next_kept_lane(unp_word_keep_q, unp_lane_q);
    assign rem_kept_w = count_keep_from(unp_word_keep_q, unp_lane_q);
    assign is_last_kept_in_word_w = (rem_kept_w <= 3'd1);
    assign is_tb_final_byte_w     = ((unp_sent_bytes_q + 12'd1) == tb_len_bytes);

    assign crc_in_valid = !loopback_bypass && slot_busy_q && !unp_eof_sent_q &&
                          unp_word_valid_q && (cur_lane_w < 3'd4);
    assign crc_in_data  = unp_word_data_q[{cur_lane_w[1:0], 3'b000} +: 8];
    assign crc_in_last  = is_tb_final_byte_w || (unp_word_last_q && is_last_kept_in_word_w);

    // Output skid buffer signals (declare early so loopback bypass can drive ready)
    logic        skid_in_valid;
    logic        skid_in_ready;
    logic [39:0] skid_in_data;
    logic        skid_in_last;

    // In normal PHY mode accept incoming 32-bit word when holding register free
    // (after slot reaches EOF, continue absorbing overflow beats to raise OVERFLOW flag)
    assign s_axis_tb_tready = loopback_bypass
                              ? (slot_busy_q && skid_in_ready)
                              : (slot_busy_q && (!unp_word_valid_q || unp_eof_sent_q));

    // Track output packet completion on m_axis_iq boundary
    assign slot_done_pulse = slot_busy_q && m_axis_iq_tvalid && m_axis_iq_tready && m_axis_iq_tlast;

    always_ff @(posedge clk) begin
        if (!rst_n || soft_rst_pulse) begin
            slot_busy_q       <= 1'b0;
            unp_word_valid_q  <= 1'b0;
            unp_word_data_q   <= 32'd0;
            unp_word_keep_q   <= 4'd0;
            unp_word_last_q   <= 1'b0;
            unp_lane_q        <= 2'd0;
            unp_sent_bytes_q  <= 12'd0;
            unp_eof_sent_q    <= 1'b0;
            underflow_pulse_q <= 1'b0;
            overflow_pulse_q  <= 1'b0;
        end else begin
            underflow_pulse_q <= 1'b0;
            overflow_pulse_q  <= 1'b0;

            if (start_slot_pulse) begin
                slot_busy_q      <= 1'b1;
                unp_word_valid_q <= 1'b0;
                unp_lane_q       <= 2'd0;
                unp_sent_bytes_q <= 12'd0;
                unp_eof_sent_q   <= 1'b0;
            end else if (slot_done_pulse) begin
                slot_busy_q <= 1'b0;
            end

            if (!loopback_bypass && slot_busy_q && !start_slot_pulse) begin
                // Extra beat arriving after TB EOF was already reached -> OVERFLOW
                if (unp_eof_sent_q) begin
                    if (s_axis_tb_tvalid && s_axis_tb_tready) begin
                        overflow_pulse_q <= 1'b1;
                    end
                end else if (!unp_word_valid_q) begin
                    if (s_axis_tb_tvalid && s_axis_tb_tready) begin
                        logic [2:0] first_l;
                        first_l = next_kept_lane(s_axis_tb_tkeep, 2'd0);
                        if (first_l < 3'd4) begin
                            unp_word_valid_q <= 1'b1;
                            unp_word_data_q  <= s_axis_tb_tdata;
                            unp_word_keep_q  <= s_axis_tb_tkeep;
                            unp_word_last_q  <= s_axis_tb_tlast;
                            unp_lane_q       <= first_l[1:0];
                        end else if (s_axis_tb_tlast) begin
                            // Empty beat marked TLAST before tb_len_bytes completed -> UNDERFLOW
                            underflow_pulse_q <= 1'b1;
                            unp_eof_sent_q    <= 1'b1;
                        end
                    end
                end else if (crc_in_valid && crc_in_ready) begin
                    unp_sent_bytes_q <= unp_sent_bytes_q + 12'd1;

                    if (is_tb_final_byte_w) begin
                        // Reached exact TB length
                        unp_eof_sent_q   <= 1'b1;
                        unp_word_valid_q <= 1'b0;
                        if (!unp_word_last_q || !is_last_kept_in_word_w) begin
                            // Either TLAST missing or extra kept bytes still present in this beat
                            overflow_pulse_q <= 1'b1;
                        end
                    end else if (is_last_kept_in_word_w) begin
                        // Exhausted this 32-bit beat before reaching tb_len_bytes
                        unp_word_valid_q <= 1'b0;
                        if (unp_word_last_q) begin
                            underflow_pulse_q <= 1'b1;
                            unp_eof_sent_q    <= 1'b1;
                        end
                    end else begin
                        // Advance to next kept lane inside this 32-bit beat
                        logic [2:0] nxt_l;
                        nxt_l = next_kept_lane(unp_word_keep_q, unp_lane_q + 2'd1);
                        unp_lane_q <= nxt_l[1:0];
                    end
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // 3. Baseband PHY Pipeline Stages
    // ------------------------------------------------------------------------
    logic        crc_out_valid, crc_out_ready;
    logic [7:0]  crc_out_data;
    logic        crc_out_last;

    logic        scram_in_valid, scram_in_ready;
    logic        scram_out_valid, scram_out_ready;
    logic [7:0]  scram_out_data;
    logic        scram_out_last;

    logic        qam_in_valid, qam_in_ready;
    logic        qam_out_valid, qam_out_ready;
    logic [31:0] qam_out_data;
    logic        qam_out_last;

    logic        re_in_valid, re_in_ready;
    logic        re_out_valid, re_out_ready;
    logic [31:0] re_out_data;
    logic        re_out_last;

    logic        ifft_in_valid, ifft_in_ready;
    logic        ifft_out_valid, ifft_out_ready;
    logic [31:0] ifft_out_data;
    logic        ifft_out_last;
    logic [7:0]  ifft_out_tuser;

    logic        clear_pipe;
    assign clear_pipe = soft_rst_pulse || loopback_bypass;

    nr_crc_gen u_crc (
        .clk             (clk),
        .rst_n           (rst_n),
        .clear_i         (clear_pipe),
        .start_slot_i    (start_slot_pulse),
        .cfg_crc_type_i  (crc_type),
        .cfg_crc_bypass_i(crc_bypass),
        .in_valid        (crc_in_valid),
        .in_ready        (crc_in_ready),
        .in_data         (crc_in_data),
        .in_last         (crc_in_last),
        .out_valid       (crc_out_valid),
        .out_ready       (crc_out_ready),
        .out_data        (crc_out_data),
        .out_last        (crc_out_last),
        .active_o        (crc_active)
    );

    nr_gold_scrambler u_scram (
        .clk             (clk),
        .rst_n           (rst_n),
        .clear_i         (clear_pipe),
        .start_slot_i    (start_slot_pulse),
        .cfg_scram_en_i  (scram_en),
        .cfg_reinit_sym_i(scram_reinit_sym),
        .cfg_mod_order_i (mod_order),
        .cfg_rnti_i      (rnti),
        .cfg_n_id_i      (n_id),
        .cfg_cw_idx_i    (cw_idx),
        .cfg_num_rb_i    (num_rb),
        .cfg_num_syms_i  (num_syms),
        .cfg_dmrs_mask_i (dmrs_sym_mask),
        .in_valid        (scram_in_valid),
        .in_ready        (scram_in_ready),
        .in_data         (crc_out_data),
        .in_last         (crc_out_last),
        .out_valid       (scram_out_valid),
        .out_ready       (scram_out_ready),
        .out_data        (scram_out_data),
        .out_last        (scram_out_last)
    );

    nr_qam_mapper u_qam (
        .clk             (clk),
        .rst_n           (rst_n),
        .clear_i         (clear_pipe),
        .start_slot_i    (start_slot_pulse),
        .cfg_mod_order_i (mod_order),
        .cfg_num_rb_i    (num_rb),
        .cfg_num_syms_i  (num_syms),
        .cfg_dmrs_mask_i (dmrs_sym_mask),
        .in_valid        (qam_in_valid),
        .in_ready        (qam_in_ready),
        .in_data         (scram_out_data),
        .in_last         (scram_out_last),
        .out_valid       (qam_out_valid),
        .out_ready       (qam_out_ready),
        .out_data        (qam_out_data),
        .out_last        (qam_out_last)
    );

    nr_re_dmrs_mapper u_re_mapper (
        .clk             (clk),
        .rst_n           (rst_n),
        .clear_i         (clear_pipe),
        .start_slot_i    (start_slot_pulse),
        .cfg_fft_size_i  (fft_size),
        .cfg_n_id_i      (n_id),
        .cfg_start_rb_i  (start_rb),
        .cfg_num_rb_i    (num_rb),
        .cfg_num_syms_i  (num_syms),
        .cfg_dmrs_mask_i (dmrs_sym_mask),
        .in_valid        (re_in_valid),
        .in_ready        (re_in_ready),
        .in_data         (qam_out_data),
        .in_last         (qam_out_last),
        .out_valid       (re_out_valid),
        .out_ready       (re_out_ready),
        .out_data        (re_out_data),
        .out_last        (re_out_last),
        .cur_sym_o       (cur_sym)
    );

    nr_ifft_cp u_ifft (
        .clk             (clk),
        .rst_n           (rst_n),
        .clear_i         (clear_pipe),
        .start_slot_i    (start_slot_pulse),
        .cfg_fft_size_i  (fft_size),
        .cfg_cp_type_i   (cp_type),
        .cfg_num_syms_i  (num_syms),
        .in_valid        (ifft_in_valid),
        .in_ready        (ifft_in_ready),
        .in_data         (re_out_data),
        .in_last         (re_out_last),
        .out_valid       (ifft_out_valid),
        .out_ready       (ifft_out_ready),
        .out_data        (ifft_out_data),
        .out_last        (ifft_out_last),
        .out_tuser       (ifft_out_tuser),
        .active_o        (ifft_active)
    );

    // ------------------------------------------------------------------------
    // 4. 8->32 LE Packer for Byte-Stage Debug Taps (DBG_TAP_SEL = 1 or 2)
    // ------------------------------------------------------------------------
    logic        tap_byte_valid;
    logic        tap_byte_ready;
    logic [7:0]  tap_byte_data;
    logic        tap_byte_last;

    logic [31:0] pack_buf_q;
    logic [1:0]  pack_cnt_q;
    logic        pack_out_valid_q;
    logic [31:0] pack_out_data_q;
    logic        pack_out_last_q;

    assign tap_byte_valid = (dbg_tap_sel == TAP_CRC)   ? crc_out_valid :
                            (dbg_tap_sel == TAP_SCRAM) ? scram_out_valid : 1'b0;
    assign tap_byte_data  = (dbg_tap_sel == TAP_CRC)   ? crc_out_data : scram_out_data;
    assign tap_byte_last  = (dbg_tap_sel == TAP_CRC)   ? crc_out_last : scram_out_last;

    assign tap_byte_ready = (!pack_out_valid_q || skid_in_ready);

    always_ff @(posedge clk) begin
        if (!rst_n || soft_rst_pulse || start_slot_pulse) begin
            pack_buf_q       <= 32'd0;
            pack_cnt_q       <= 2'd0;
            pack_out_valid_q <= 1'b0;
            pack_out_data_q  <= 32'd0;
            pack_out_last_q  <= 1'b0;
        end else begin
            if (pack_out_valid_q && skid_in_ready) begin
                pack_out_valid_q <= 1'b0;
                pack_out_last_q  <= 1'b0;
            end

            if (tap_byte_valid && tap_byte_ready) begin
                logic [31:0] nxt_word;
                nxt_word = (pack_cnt_q == 2'd0) ? 32'd0 : pack_buf_q;
                nxt_word[{pack_cnt_q, 3'b000} +: 8] = tap_byte_data;
                pack_buf_q <= nxt_word;

                if ((pack_cnt_q == 2'd3) || tap_byte_last) begin
                    pack_out_valid_q <= 1'b1;
                    pack_out_data_q  <= nxt_word;
                    pack_out_last_q  <= tap_byte_last;
                    pack_cnt_q       <= 2'd0;
                    pack_buf_q       <= 32'd0;
                end else begin
                    pack_cnt_q <= pack_cnt_q + 2'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // 5. Debug Tap Routing & Output Skid Buffer
    // ------------------------------------------------------------------------
    always_comb begin
        // Default internal interconnects
        crc_out_ready   = (dbg_tap_sel == TAP_CRC)     ? tap_byte_ready : scram_in_ready;
        scram_in_valid  = (dbg_tap_sel != TAP_CRC)     ? crc_out_valid  : 1'b0;

        scram_out_ready = (dbg_tap_sel == TAP_SCRAM)   ? tap_byte_ready : qam_in_ready;
        qam_in_valid    = ((dbg_tap_sel == TAP_QAM) ||
                           (dbg_tap_sel == TAP_RE_GRID) ||
                           (dbg_tap_sel == TAP_IQ_OUT)) ? scram_out_valid : 1'b0;

        qam_out_ready   = (dbg_tap_sel == TAP_QAM)     ? skid_in_ready  : re_in_ready;
        re_in_valid     = ((dbg_tap_sel == TAP_RE_GRID) ||
                           (dbg_tap_sel == TAP_IQ_OUT)) ? qam_out_valid : 1'b0;

        re_out_ready    = (dbg_tap_sel == TAP_RE_GRID) ? skid_in_ready  : ifft_in_ready;
        ifft_in_valid   = (dbg_tap_sel == TAP_IQ_OUT)  ? re_out_valid   : 1'b0;

        ifft_out_ready  = (dbg_tap_sel == TAP_IQ_OUT)  ? skid_in_ready  : 1'b0;

        if (loopback_bypass) begin
            skid_in_valid = slot_busy_q && s_axis_tb_tvalid;
            skid_in_data  = {8'd0, s_axis_tb_tdata};
            skid_in_last  = s_axis_tb_tlast;
        end else begin
            case (dbg_tap_sel)
                TAP_CRC,
                TAP_SCRAM: begin
                    skid_in_valid = pack_out_valid_q;
                    skid_in_data  = {8'd0, pack_out_data_q};
                    skid_in_last  = pack_out_last_q;
                end
                TAP_QAM: begin
                    skid_in_valid = qam_out_valid;
                    skid_in_data  = {8'd0, qam_out_data};
                    skid_in_last  = qam_out_last;
                end
                TAP_RE_GRID: begin
                    skid_in_valid = re_out_valid;
                    skid_in_data  = {8'd0, re_out_data};
                    skid_in_last  = re_out_last;
                end
                default: begin // TAP_IQ_OUT
                    skid_in_valid = ifft_out_valid;
                    skid_in_data  = {ifft_out_tuser, ifft_out_data};
                    skid_in_last  = ifft_out_last;
                end
            endcase
        end
    end

    logic [39:0] skid_out_data;
    axis_skid_buf #(.WIDTH(40)) u_out_skid (
        .clk      (clk),
        .rst_n    (rst_n),
        .clear_i  (soft_rst_pulse),
        .s_valid  (skid_in_valid),
        .s_ready  (skid_in_ready),
        .s_data   (skid_in_data),
        .s_last   (skid_in_last),
        .m_valid  (m_axis_iq_tvalid),
        .m_ready  (m_axis_iq_tready),
        .m_data   (skid_out_data),
        .m_last   (m_axis_iq_tlast),
        .level_o  (skid_level)
    );

    assign m_axis_iq_tdata = skid_out_data[31:0];
    assign m_axis_iq_tuser = skid_out_data[39:32];

endmodule
