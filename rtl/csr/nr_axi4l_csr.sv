// ============================================================================
// File: rtl/csr/nr_axi4l_csr.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: AXI4-Lite slave register file (0x00..0x28) with W1C IRQ/ERR
//              handling, slot config validation, PKT_CNT, and PERF_CYC.
// ============================================================================
module nr_axi4l_csr (
    input  logic        clk,
    input  logic        rst_n,

    // AXI4-Lite Slave Interface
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

    // Decoded configuration & control outputs
    output logic        en_o,
    output logic        soft_rst_pulse_o,
    output logic        start_slot_pulse_o,
    output logic [2:0]  dbg_tap_sel_o,
    output logic        loopback_bypass_o,

    output logic [1:0]  mod_order_o,
    output logic [1:0]  fft_size_o,
    output logic        cp_type_o,
    output logic        crc_type_o,
    output logic        crc_bypass_o,
    output logic        scram_en_o,
    output logic [11:0] tb_len_bytes_o,

    output logic [15:0] rnti_o,
    output logic [9:0]  n_id_o,
    output logic        cw_idx_o,
    output logic        scram_reinit_sym_o,

    output logic [7:0]  start_rb_o,
    output logic [7:0]  num_rb_o,
    output logic [7:0]  num_syms_o,
    output logic [7:0]  dmrs_sym_mask_o,

    // Hardware status & interrupt inputs
    input  logic        busy_i,
    input  logic        crc_active_i,
    input  logic        ifft_active_i,
    input  logic [7:0]  cur_sym_i,
    input  logic [7:0]  fifo_lvl_i,
    input  logic        slot_done_pulse_i,
    input  logic        underflow_pulse_i,
    input  logic        overflow_pulse_i,

    output logic        irq_o
);
    import nr_phy_pkg::*;

    // Register storage
    logic        ctrl_en_q;
    logic [2:0]  ctrl_dbg_tap_q;
    logic        ctrl_loopback_q;

    logic [31:0] cfg_slot_q;
    logic [31:0] cfg_scram_q;
    logic [31:0] cfg_grid_q;

    logic [3:0]  irq_en_q;
    logic [3:0]  irq_stat_q;
    logic [3:0]  err_stat_q;
    logic        done_q;

    logic [31:0] pkt_cnt_q;
    logic [31:0] perf_cyc_q;

    // AXI4-Lite channel holding registers
    logic        aw_hold_q;
    logic [7:0]  aw_addr_q;
    logic        w_hold_q;
    logic [31:0] w_data_q;
    logic [3:0]  w_strb_q;

    assign s_axil_awready = !aw_hold_q && !s_axil_bvalid;
    assign s_axil_wready  = !w_hold_q  && !s_axil_bvalid;
    assign s_axil_arready = !s_axil_rvalid;

    logic        aw_eff_valid;
    logic [7:0]  aw_eff_addr;
    logic        w_eff_valid;
    logic [31:0] w_eff_data;
    logic [3:0]  w_eff_strb;
    logic        wr_fire;

    always_comb begin
        aw_eff_valid = aw_hold_q || (s_axil_awvalid && s_axil_awready);
        aw_eff_addr  = aw_hold_q ? aw_addr_q : s_axil_awaddr;
        w_eff_valid  = w_hold_q  || (s_axil_wvalid && s_axil_wready);
        w_eff_data   = w_hold_q  ? w_data_q  : s_axil_wdata;
        w_eff_strb   = w_hold_q  ? w_strb_q  : s_axil_wstrb;
        wr_fire      = aw_eff_valid && w_eff_valid && !s_axil_bvalid;
    end

    // Byte-strobe merge helper
    function automatic logic [31:0] merge_wstrb(
        input logic [31:0] cur_val,
        input logic [31:0] new_val,
        input logic [3:0]  strb
    );
        logic [31:0] res;
        res = cur_val;
        if (strb[0]) res[ 7: 0] = new_val[ 7: 0];
        if (strb[1]) res[15: 8] = new_val[15: 8];
        if (strb[2]) res[23:16] = new_val[23:16];
        if (strb[3]) res[31:24] = new_val[31:24];
        merge_wstrb = res;
    endfunction

    // Export config fields
    assign en_o               = ctrl_en_q;
    assign dbg_tap_sel_o      = ctrl_dbg_tap_q;
    assign loopback_bypass_o  = ctrl_loopback_q;

    assign mod_order_o        = cfg_slot_q[1:0];
    assign fft_size_o         = cfg_slot_q[3:2];
    assign cp_type_o          = cfg_slot_q[4];
    assign crc_type_o         = cfg_slot_q[5];
    assign crc_bypass_o       = cfg_slot_q[6];
    assign scram_en_o         = cfg_slot_q[7];
    assign tb_len_bytes_o     = cfg_slot_q[19:8];

    assign rnti_o             = cfg_scram_q[15:0];
    assign n_id_o             = cfg_scram_q[25:16];
    assign cw_idx_o           = cfg_scram_q[26];
    assign scram_reinit_sym_o = cfg_scram_q[31];

    assign start_rb_o         = cfg_grid_q[7:0];
    assign num_rb_o           = cfg_grid_q[15:8];
    assign num_syms_o         = cfg_grid_q[23:16];
    assign dmrs_sym_mask_o    = cfg_grid_q[31:24];

    assign irq_o = |(irq_stat_q & irq_en_q);

    // Combinational config check on current registers
    logic [3:0] cfg_err_now;
    always_comb begin
        cfg_err_now = validate_cfg_fn(
            cfg_slot_q[1:0],
            cfg_slot_q[3:2],
            cfg_slot_q[5],
            cfg_slot_q[6],
            cfg_slot_q[19:8],
            cfg_grid_q[7:0],
            cfg_grid_q[15:8],
            cfg_grid_q[23:16],
            cfg_grid_q[31:24]
        );
    end

    // Read mux
    logic [31:0] rdata_comb;
    always_comb begin
        case (s_axil_araddr[7:2])
            6'h00: rdata_comb = {25'd0, ctrl_loopback_q, ctrl_dbg_tap_q, 2'b00, ctrl_en_q};
            6'h01: rdata_comb = {12'd0, cfg_slot_q[19:0]};
            6'h02: rdata_comb = {cfg_scram_q[31], 4'd0, cfg_scram_q[26:0]};
            6'h03: rdata_comb = cfg_grid_q;
            6'h04: rdata_comb = {12'd0, fifo_lvl_i, cur_sym_i, ifft_active_i, crc_active_i, done_q, busy_i};
            6'h05: rdata_comb = {28'd0, irq_en_q};
            6'h06: rdata_comb = {28'd0, irq_stat_q};
            6'h07: rdata_comb = {28'd0, err_stat_q};
            6'h08: rdata_comb = pkt_cnt_q;
            6'h09: rdata_comb = perf_cyc_q;
            6'h0A: rdata_comb = HW_VERSION;
            default: rdata_comb = 32'd0;
        endcase
    end

    logic        wr_unmapped;
    logic        rd_unmapped;
    assign wr_unmapped = (aw_eff_addr[7:2] > 6'h0A);
    assign rd_unmapped = (s_axil_araddr[7:2] > 6'h0A);

    // Register writes
    logic [31:0] ctrl_wr_merged;
    logic        wr_ctrl;
    logic        req_soft_rst;
    logic        req_start_slot;
    logic        valid_start_pulse;
    logic        cfg_err_pulse;
    logic [3:0]  irq_w1c_mask;
    logic [3:0]  err_w1c_mask;
    logic [3:0]  hw_irq_pulses;

    always_comb begin
        wr_ctrl        = wr_fire && (aw_eff_addr[7:2] == 6'h00);
        ctrl_wr_merged = merge_wstrb(
            {25'd0, ctrl_loopback_q, ctrl_dbg_tap_q, 2'b00, ctrl_en_q},
            w_eff_data,
            w_eff_strb
        );
        req_soft_rst      = wr_ctrl && w_eff_strb[0] && w_eff_data[1];
        req_start_slot    = wr_ctrl && w_eff_strb[0] && w_eff_data[2] && !req_soft_rst;
        valid_start_pulse = req_start_slot && ctrl_wr_merged[0] && !busy_i &&
                            (ctrl_wr_merged[6] || (cfg_err_now == 4'b0000));
        cfg_err_pulse     = req_start_slot && ctrl_wr_merged[0] && !busy_i &&
                            !ctrl_wr_merged[6] && (cfg_err_now != 4'b0000);

        irq_w1c_mask = (wr_fire && (aw_eff_addr[7:2] == 6'h06) && w_eff_strb[0]) ? w_eff_data[3:0] : 4'b0000;
        err_w1c_mask = (wr_fire && (aw_eff_addr[7:2] == 6'h07) && w_eff_strb[0]) ? w_eff_data[3:0] : 4'b0000;

        hw_irq_pulses[IRQ_BIT_SLOT_DONE] = slot_done_pulse_i;
        hw_irq_pulses[IRQ_BIT_CFG_ERR]   = cfg_err_pulse;
        hw_irq_pulses[IRQ_BIT_UNDERFLOW] = underflow_pulse_i;
        hw_irq_pulses[IRQ_BIT_OVERFLOW]  = overflow_pulse_i;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ctrl_en_q          <= 1'b0;
            ctrl_dbg_tap_q     <= 3'd0;
            ctrl_loopback_q    <= 1'b0;
            cfg_slot_q         <= 32'h0001_0080;
            cfg_scram_q        <= 32'h0000_0001;
            cfg_grid_q         <= 32'h0001_0400;
            irq_en_q           <= 4'b0000;
            irq_stat_q         <= 4'b0000;
            err_stat_q         <= 4'b0000;
            done_q             <= 1'b0;
            pkt_cnt_q          <= 32'd0;
            perf_cyc_q         <= 32'd0;
            soft_rst_pulse_o   <= 1'b0;
            start_slot_pulse_o <= 1'b0;

            aw_hold_q          <= 1'b0;
            aw_addr_q          <= 8'd0;
            w_hold_q           <= 1'b0;
            w_data_q           <= 32'd0;
            w_strb_q           <= 4'd0;
            s_axil_bvalid      <= 1'b0;
            s_axil_bresp       <= 2'b00;
            s_axil_rvalid      <= 1'b0;
            s_axil_rresp       <= 2'b00;
            s_axil_rdata       <= 32'd0;
        end else begin
            // Default 1-cycle pulses
            soft_rst_pulse_o   <= req_soft_rst;
            start_slot_pulse_o <= valid_start_pulse;

            // AXI4-Lite write holding logic
            if (wr_fire) begin
                aw_hold_q     <= 1'b0;
                w_hold_q      <= 1'b0;
                s_axil_bvalid <= 1'b1;
                s_axil_bresp  <= wr_unmapped ? 2'b10 : 2'b00;
            end else begin
                if (s_axil_awvalid && s_axil_awready) begin
                    aw_hold_q <= 1'b1;
                    aw_addr_q <= s_axil_awaddr;
                end
                if (s_axil_wvalid && s_axil_wready) begin
                    w_hold_q <= 1'b1;
                    w_data_q <= s_axil_wdata;
                    w_strb_q <= s_axil_wstrb;
                end
                if (s_axil_bvalid && s_axil_bready) begin
                    s_axil_bvalid <= 1'b0;
                end
            end

            // AXI4-Lite read logic
            if (s_axil_arvalid && s_axil_arready) begin
                s_axil_rvalid <= 1'b1;
                s_axil_rresp  <= rd_unmapped ? 2'b10 : 2'b00;
                s_axil_rdata  <= rdata_comb;
            end else if (s_axil_rvalid && s_axil_rready) begin
                s_axil_rvalid <= 1'b0;
            end

            // Register writes
            if (wr_fire) begin
                case (aw_eff_addr[7:2])
                    6'h00: begin
                        ctrl_en_q       <= ctrl_wr_merged[0];
                        ctrl_dbg_tap_q  <= ctrl_wr_merged[5:3];
                        ctrl_loopback_q <= ctrl_wr_merged[6];
                    end
                    6'h01: cfg_slot_q  <= merge_wstrb(cfg_slot_q, w_eff_data, w_eff_strb) & 32'h000F_FFFF;
                    6'h02: cfg_scram_q <= merge_wstrb(cfg_scram_q, w_eff_data, w_eff_strb) & 32'h87FF_FFFF;
                    6'h03: cfg_grid_q  <= merge_wstrb(cfg_grid_q, w_eff_data, w_eff_strb);
                    6'h05: if (w_eff_strb[0]) irq_en_q <= w_eff_data[3:0];
                    default: ;
                endcase
            end

            // W1C IRQ_STAT with HW set priority
`ifdef BUG_CSR_W1C_STICKY
            // Intentional DV mutation: ignore W1C write clear bits on IRQ_STAT
            irq_stat_q <= irq_stat_q | hw_irq_pulses;
`else
            irq_stat_q <= (irq_stat_q & ~irq_w1c_mask) | hw_irq_pulses;
`endif

            // W1C ERR_STAT with HW error latch on invalid start_slot
            err_stat_q <= (err_stat_q & ~err_w1c_mask) | (cfg_err_pulse ? cfg_err_now : 4'b0000);

            // Done sticky flag
            if (req_soft_rst || valid_start_pulse) begin
                done_q <= 1'b0;
            end else if (slot_done_pulse_i) begin
                done_q <= 1'b1;
            end

            // Packet & cycle counters
            if (slot_done_pulse_i) begin
                pkt_cnt_q <= pkt_cnt_q + 32'd1;
            end

            if (req_soft_rst || valid_start_pulse) begin
                perf_cyc_q <= 32'd0;
            end else if (busy_i) begin
                perf_cyc_q <= perf_cyc_q + 32'd1;
            end
        end
    end

endmodule
