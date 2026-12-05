// ============================================================================
// File: rtl/phy/nr_re_dmrs_mapper.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: 3GPP TS 38.211 PDSCH subcarrier/PRB mapper and Type-1 DM-RS
//              QPSK pilot injector. Buffers one OFDM symbol (up to 256 bins).
// ============================================================================
module nr_re_dmrs_mapper (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear_i,
    input  logic        start_slot_i,

    input  logic [1:0]  cfg_fft_size_i,
    input  logic [9:0]  cfg_n_id_i,
    input  logic [7:0]  cfg_start_rb_i,
    input  logic [7:0]  cfg_num_rb_i,
    input  logic [7:0]  cfg_num_syms_i,
    input  logic [7:0]  cfg_dmrs_mask_i,

    // Data QAM symbol stream input
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [31:0] in_data,
    input  logic        in_last,

    // Frequency-domain RE grid bin stream output
    output logic        out_valid,
    input  logic        out_ready,
    output logic [31:0] out_data,
    output logic        out_last,

    output logic [7:0]  cur_sym_o
);
    import nr_phy_pkg::*;

    typedef enum logic [2:0] {
        ST_IDLE      = 3'd0,
        ST_ZERO_MEM  = 3'd1,
        ST_DMRS_SKIP = 3'd2,
        ST_FILL_SYM  = 3'd3,
        ST_EMIT_SYM  = 3'd4
    } re_state_e;

    re_state_e   state_q;
    logic [7:0]  sym_q;
    logic [7:0]  rb_q;
    logic [3:0]  k_q;
    logic [8:0]  bin_q;
    logic [7:0]  skip_cnt_q;
    logic [30:0] dmrs_x1_q, dmrs_x2_q;

    // 1-OFDM-symbol grid storage (cleared before sym 0 and while emitting each bin)
    logic [31:0] sym_grid_q [0:255];

    logic [8:0]  n_fft_w;
    logic [7:0]  n_rb_max_w;
    logic        is_dmrs_sym;
    logic        is_dmrs_re;

    assign n_fft_w     = 9'(fft_bins_fn(cfg_fft_size_i));
    assign n_rb_max_w  = 8'(max_rb_fn(cfg_fft_size_i));
    assign is_dmrs_sym = (sym_q < 8'd8) && cfg_dmrs_mask_i[sym_q[2:0]];
    assign is_dmrs_re  = is_dmrs_sym && (k_q[0] == 1'b0);
    assign cur_sym_o   = sym_q;

    // Compute FFT bin for (start_rb + rb_q)*12 + k_q
    logic [8:0]  sc_idx_w;
    logic [8:0]  half_active_w;
    logic [8:0]  target_bin_w;

    always_comb begin
        sc_idx_w      = ({1'b0, cfg_start_rb_i} + {1'b0, rb_q}) * 9'd12 + 9'(k_q);
        half_active_w = {1'b0, n_rb_max_w} * 9'd6;
        if (sc_idx_w < half_active_w) begin
            target_bin_w = n_fft_w - half_active_w + sc_idx_w;
        end else begin
            target_bin_w = 9'd1 + sc_idx_w - half_active_w;
        end
`ifdef BUG_DMRS_POS
        if (is_dmrs_re) begin
            // Intentional DV mutation: misplace DM-RS pilot by +1 subcarrier bin
            target_bin_w = (target_bin_w + 9'd1) & (n_fft_w - 9'd1);
        end
`endif
    end

    // Advance Gold LFSRs by 2 bits per cycle (for 1 QPSK DM-RS pilot pair or PRB skip pair)
    logic        dmrs_b0, dmrs_b1;
    logic [30:0] dmrs_x1_s1, dmrs_x2_s1;
    logic [30:0] dmrs_x1_s2, dmrs_x2_s2;

    always_comb begin
        dmrs_b0    = dmrs_x1_q[0] ^ dmrs_x2_q[0];
        dmrs_x1_s1 = gold_step_x1(dmrs_x1_q);
        dmrs_x2_s1 = gold_step_x2(dmrs_x2_q);
        dmrs_b1    = dmrs_x1_s1[0] ^ dmrs_x2_s1[0];
        dmrs_x1_s2 = gold_step_x1(dmrs_x1_s1);
        dmrs_x2_s2 = gold_step_x2(dmrs_x2_s1);
    end

    function automatic logic [30:0] dmrs_c_init_fn(
        input logic [9:0] n_id,
        input logic [7:0] sym
    );
        logic [31:0] tmp;
        tmp = ((32'd1 << 17) * (32'(sym) + 32'd1) * (32'd2 * 32'(n_id) + 32'd1)) +
              (32'd2 * 32'(n_id));
        dmrs_c_init_fn = tmp[30:0];
    endfunction

    // DM-RS initial seed for sym_q
    logic [30:0] sym_dmrs_cinit;
    assign sym_dmrs_cinit = dmrs_c_init_fn(cfg_n_id_i, sym_q);

    assign in_ready = (state_q == ST_FILL_SYM) && !is_dmrs_re;

    // Emit stall-free read from sym_grid_q
    logic [7:0]  skip_total_w;
    assign skip_total_w = cfg_start_rb_i * 8'd6;

    always_ff @(posedge clk) begin
        if (!rst_n || clear_i) begin
            state_q    <= ST_IDLE;
            sym_q      <= 8'd0;
            rb_q       <= 8'd0;
            k_q        <= 4'd0;
            bin_q      <= 9'd0;
            skip_cnt_q <= 8'd0;
            dmrs_x1_q  <= 31'd0;
            dmrs_x2_q  <= 31'd0;
            out_valid  <= 1'b0;
            out_data   <= 32'd0;
            out_last   <= 1'b0;
        end else if (start_slot_i) begin
            state_q    <= ST_ZERO_MEM;
            sym_q      <= 8'd0;
            rb_q       <= 8'd0;
            k_q        <= 4'd0;
            bin_q      <= 9'd0;
            skip_cnt_q <= 8'd0;
            out_valid  <= 1'b0;
            out_data   <= 32'd0;
            out_last   <= 1'b0;
        end else begin
            if (out_valid && out_ready) begin
                out_valid <= 1'b0;
                out_last  <= 1'b0;
            end

            case (state_q)
                ST_IDLE: ;

                ST_ZERO_MEM: begin
                    sym_grid_q[bin_q[7:0]] <= 32'd0;
                    if (bin_q + 9'd1 == n_fft_w) begin
                        bin_q     <= 9'd0;
                        dmrs_x1_q <= X1_NC1600;
                        dmrs_x2_q <= gold_x2_nc1600(sym_dmrs_cinit);
                        if (is_dmrs_sym && (skip_total_w != 8'd0)) begin
                            skip_cnt_q <= 8'd0;
                            state_q    <= ST_DMRS_SKIP;
                        end else begin
                            state_q    <= ST_FILL_SYM;
                        end
                    end else begin
                        bin_q <= bin_q + 9'd1;
                    end
                end

                ST_DMRS_SKIP: begin
                    dmrs_x1_q <= dmrs_x1_s2;
                    dmrs_x2_q <= dmrs_x2_s2;
                    if (skip_cnt_q + 8'd1 == skip_total_w) begin
                        state_q <= ST_FILL_SYM;
                    end else begin
                        skip_cnt_q <= skip_cnt_q + 8'd1;
                    end
                end

                ST_FILL_SYM: begin
                    if (is_dmrs_re || (in_valid && in_ready)) begin
                        if (is_dmrs_re) begin
                            sym_grid_q[target_bin_w[7:0]] <= {
                                (dmrs_b1 ? -DMRS_AMP_Q214 : DMRS_AMP_Q214),
                                (dmrs_b0 ? -DMRS_AMP_Q214 : DMRS_AMP_Q214)
                            };
                            dmrs_x1_q <= dmrs_x1_s2;
                            dmrs_x2_q <= dmrs_x2_s2;
                        end else begin
                            sym_grid_q[target_bin_w[7:0]] <= in_data;
                        end

                        if (k_q == 4'd11) begin
                            k_q <= 4'd0;
                            if (rb_q + 8'd1 == cfg_num_rb_i) begin
                                rb_q    <= 8'd0;
                                bin_q   <= 9'd0;
                                state_q <= ST_EMIT_SYM;
                            end else begin
                                rb_q <= rb_q + 8'd1;
                            end
                        end else begin
                            k_q <= k_q + 4'd1;
                        end
                    end
                end

                ST_EMIT_SYM: begin
                    if (!out_valid || out_ready) begin
                        out_valid <= 1'b1;
                        out_data  <= sym_grid_q[bin_q[7:0]];
                        out_last  <= (sym_q + 8'd1 == cfg_num_syms_i) && (bin_q + 9'd1 == n_fft_w);
                        // Clear bin in place so next symbol begins cleanly with zeroed guards/DC
                        sym_grid_q[bin_q[7:0]] <= 32'd0;

                        if (bin_q + 9'd1 == n_fft_w) begin
                            bin_q <= 9'd0;
                            if (sym_q + 8'd1 == cfg_num_syms_i) begin
                                state_q <= ST_IDLE;
                            end else begin
                                logic [7:0]  nxt_sym;
                                logic        nxt_is_dmrs;
                                nxt_sym     = sym_q + 8'd1;
                                nxt_is_dmrs = (nxt_sym < 8'd8) && cfg_dmrs_mask_i[nxt_sym[2:0]];
                                sym_q       <= nxt_sym;
                                rb_q        <= 8'd0;
                                k_q         <= 4'd0;
                                dmrs_x1_q   <= X1_NC1600;
                                dmrs_x2_q   <= gold_x2_nc1600(dmrs_c_init_fn(cfg_n_id_i, nxt_sym));
                                if (nxt_is_dmrs && (skip_total_w != 8'd0)) begin
                                    skip_cnt_q <= 8'd0;
                                    state_q    <= ST_DMRS_SKIP;
                                end else begin
                                    state_q    <= ST_FILL_SYM;
                                end
                            end
                        end else begin
                            bin_q <= bin_q + 9'd1;
                        end
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
