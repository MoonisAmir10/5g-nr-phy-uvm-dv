// ============================================================================
// File: rtl/phy/nr_ifft_cp.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Fixed-point radix-2 DIF IFFT (64/128/256) with symmetric
//              Q1.15 rounding, Q2.14 output scaling & saturation (or wrap bug),
//              and normal/extended Cyclic Prefix insertion.
// ============================================================================
module nr_ifft_cp (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear_i,
    input  logic        start_slot_i,

    input  logic [1:0]  cfg_fft_size_i,
    input  logic        cfg_cp_type_i,
    input  logic [7:0]  cfg_num_syms_i,

    // Frequency-domain RE grid input {im[15:0], re[15:0]}
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [31:0] in_data,
    input  logic        in_last,

    // Time-domain IQ + CP output {im[15:0], re[15:0]} + TUSER
    output logic        out_valid,
    input  logic        out_ready,
    output logic [31:0] out_data,
    output logic        out_last,
    output logic [7:0]  out_tuser,

    output logic        active_o
);
    import nr_phy_pkg::*;

    typedef enum logic [2:0] {
        ST_IDLE      = 3'd0,
        ST_LOAD      = 3'd1,
        ST_IFFT      = 3'd2,
        ST_BITREV    = 3'd3,
        ST_EMIT_CP   = 3'd4,
        ST_EMIT_DATA = 3'd5
    } ifft_state_e;

    ifft_state_e state_q;

    logic [7:0]  sym_q;
    logic [8:0]  idx_q;
    logic [3:0]  stage_q;
    logic [6:0]  bfly_q;

    // Internal 32-bit signed complex symbol memory (zero intermediate overflow)
    logic signed [31:0] buf_re_q [0:255];
    logic signed [31:0] buf_im_q [0:255];

    // Bit-reversed & scaled 16-bit Q2.14 output buffer
    logic signed [15:0] out_re_q [0:255];
    logic signed [15:0] out_im_q [0:255];

    logic [8:0]  n_fft_w;
    logic [7:0]  n_half_w;
    logic [3:0]  n_stages_w;
    logic [5:0]  out_shift_w;
    logic [7:0]  cp_len_w;

    assign n_fft_w     = 9'(fft_bins_fn(cfg_fft_size_i));
    assign n_half_w    = n_fft_w[8:1];
    assign n_stages_w  = 4'(fft_stages_fn(cfg_fft_size_i));
    assign out_shift_w = 6'(ifft_out_shift_fn(cfg_fft_size_i));

    always_comb begin
        logic [7:0] raw_cp;
        raw_cp = 8'(cp_len_fn(cfg_fft_size_i, cfg_cp_type_i, sym_q[3:0]));
`ifdef BUG_CP_DROP1
        // Intentional DV mutation: drop 1 Cyclic Prefix sample per OFDM symbol
        cp_len_w = (raw_cp > 8'd0) ? (raw_cp - 8'd1) : 8'd0;
`else
        cp_len_w = raw_cp;
`endif
    end

    // Radix-2 DIF butterfly address & twiddle calculation
    logic [7:0]  bf_i0, bf_i1;
    logic [6:0]  bf_tw_addr;
    always_comb begin
        logic [31:0] p_shift;
        logic [31:0] low_mask;
        logic [31:0] bfly_u;
        logic [31:0] j_val;
        logic [31:0] blk_hi;
        logic [31:0] tw_idx;
        logic [31:0] tw_scale;

        p_shift  = 32'(n_stages_w) - 32'd1 - 32'(stage_q);
        low_mask = (32'd1 << p_shift) - 32'd1;
        bfly_u   = {25'd0, bfly_q};
        j_val    = bfly_u & low_mask;
        blk_hi   = (bfly_u & ~low_mask) << 1;

        bf_i0    = 8'(blk_hi | j_val);
        bf_i1    = 8'(blk_hi | (32'd1 << p_shift) | j_val);
        tw_idx   = j_val << 32'(stage_q);
        tw_scale = 32'd8 - 32'(n_stages_w);
        bf_tw_addr = 7'(tw_idx << tw_scale);
    end

    // Combinational butterfly arithmetic
    logic signed [31:0] u_re_w, u_im_w, v_re_w, v_im_w;
    logic signed [31:0] new_u_re_w, new_u_im_w, new_v_re_w, new_v_im_w;
    logic signed [31:0] d_re_w, d_im_w;
    logic signed [15:0] wr_w, wi_w;
    logic signed [47:0] prod_re_w, prod_im_w;

    always_comb begin
        u_re_w = buf_re_q[bf_i0];
        u_im_w = buf_im_q[bf_i0];
        v_re_w = buf_re_q[bf_i1];
        v_im_w = buf_im_q[bf_i1];

        new_u_re_w = u_re_w + v_re_w;
        new_u_im_w = u_im_w + v_im_w;
        d_re_w     = u_re_w - v_re_w;
        d_im_w     = u_im_w - v_im_w;

        wr_w = tw_re_q15(bf_tw_addr);
`ifdef BUG_IFFT_CONJ
        // Intentional DV mutation: conjugate twiddle factor (computes FFT instead of IFFT)
        wi_w = -tw_im_q15(bf_tw_addr);
`else
        wi_w = tw_im_q15(bf_tw_addr);
`endif

        prod_re_w  = (48'(d_re_w) * 48'(wr_w)) - (48'(d_im_w) * 48'(wi_w));
        prod_im_w  = (48'(d_re_w) * 48'(wi_w)) + (48'(d_im_w) * 48'(wr_w));

        new_v_re_w = 32'(round_shift_pos_i48(prod_re_w, 32'd15));
        new_v_im_w = 32'(round_shift_pos_i48(prod_im_w, 32'd15));
    end

    // Bit-reversal + output scale/saturation helpers
    function automatic logic [7:0] bitrev_fn(
        input logic [7:0] idx,
        input logic [3:0] m_bits
    );
        logic [7:0] r;
        r = 8'd0;
        for (int b = 0; b < 8; b++) begin
            if (b < int'(m_bits)) begin
                r = (r << 1) | {7'd0, idx[b]};
            end
        end
        bitrev_fn = r;
    endfunction

    function automatic logic signed [15:0] sat_or_wrap_i16(input logic signed [47:0] v);
`ifdef BUG_IFFT_OVF_WRAP
        // Intentional DV mutation: two's-complement wrap instead of Q2.14 saturation
        sat_or_wrap_i16 = v[15:0];
`else
        if (v > 48'sd32767)       sat_or_wrap_i16 = 16'sd32767;
        else if (v < -48'sd32768) sat_or_wrap_i16 = -16'sd32768;
        else                      sat_or_wrap_i16 = v[15:0];
`endif
    endfunction

    logic [7:0]         bitrev_src_w;
    logic signed [47:0] scaled_re_w, scaled_im_w;
    always_comb begin
        bitrev_src_w = bitrev_fn(idx_q[7:0], n_stages_w);
        scaled_re_w  = round_shift_pos_i48(48'(buf_re_q[bitrev_src_w]), {26'd0, out_shift_w});
        scaled_im_w  = round_shift_pos_i48(48'(buf_im_q[bitrev_src_w]), {26'd0, out_shift_w});
    end

    // CP source sample address
    logic [7:0] cp_src_idx_w;
    assign cp_src_idx_w = 8'(n_fft_w - {1'b0, cp_len_w} + idx_q);

    assign in_ready = (state_q == ST_LOAD);
    assign active_o = (state_q != ST_IDLE) || out_valid;

    always_ff @(posedge clk) begin
        if (!rst_n || clear_i) begin
            state_q   <= ST_IDLE;
            sym_q     <= 8'd0;
            idx_q     <= 9'd0;
            stage_q   <= 4'd0;
            bfly_q    <= 7'd0;
            out_valid <= 1'b0;
            out_data  <= 32'd0;
            out_last  <= 1'b0;
            out_tuser <= 8'd0;
        end else if (start_slot_i) begin
            state_q   <= ST_LOAD;
            sym_q     <= 8'd0;
            idx_q     <= 9'd0;
            stage_q   <= 4'd0;
            bfly_q    <= 7'd0;
            out_valid <= 1'b0;
            out_data  <= 32'd0;
            out_last  <= 1'b0;
            out_tuser <= 8'd0;
        end else begin
            if (out_valid && out_ready) begin
                out_valid <= 1'b0;
                out_last  <= 1'b0;
            end

            case (state_q)
                ST_IDLE: ;

                ST_LOAD: begin
                    if (in_valid && in_ready) begin
                        buf_re_q[idx_q[7:0]] <= 32'(signed'(in_data[15:0]));
                        buf_im_q[idx_q[7:0]] <= 32'(signed'(in_data[31:16]));
                        if (idx_q + 9'd1 == n_fft_w) begin
                            idx_q   <= 9'd0;
                            stage_q <= 4'd0;
                            bfly_q  <= 7'd0;
                            state_q <= ST_IFFT;
                        end else begin
                            idx_q <= idx_q + 9'd1;
                        end
                    end
                end

                ST_IFFT: begin
                    buf_re_q[bf_i0] <= new_u_re_w;
                    buf_im_q[bf_i0] <= new_u_im_w;
                    buf_re_q[bf_i1] <= new_v_re_w;
                    buf_im_q[bf_i1] <= new_v_im_w;

                    if ({1'b0, bfly_q} + 8'd1 == n_half_w) begin
                        bfly_q <= 7'd0;
                        if (stage_q + 4'd1 == n_stages_w) begin
                            idx_q   <= 9'd0;
                            state_q <= ST_BITREV;
                        end else begin
                            stage_q <= stage_q + 4'd1;
                        end
                    end else begin
                        bfly_q <= bfly_q + 7'd1;
                    end
                end

                ST_BITREV: begin
                    out_re_q[idx_q[7:0]] <= sat_or_wrap_i16(scaled_re_w);
                    out_im_q[idx_q[7:0]] <= sat_or_wrap_i16(scaled_im_w);
                    if (idx_q + 9'd1 == n_fft_w) begin
                        idx_q   <= 9'd0;
                        state_q <= (cp_len_w != 8'd0) ? ST_EMIT_CP : ST_EMIT_DATA;
                    end else begin
                        idx_q <= idx_q + 9'd1;
                    end
                end

                ST_EMIT_CP: begin
                    if (!out_valid || out_ready) begin
                        out_valid <= 1'b1;
                        out_data  <= {out_im_q[cp_src_idx_w], out_re_q[cp_src_idx_w]};
                        out_last  <= 1'b0;
                        out_tuser <= {(sym_q == 8'd0 && idx_q == 9'd0), cfg_fft_size_i, 1'b1, sym_q[3:0]};
                        if (idx_q + 9'd1 == {1'b0, cp_len_w}) begin
                            idx_q   <= 9'd0;
                            state_q <= ST_EMIT_DATA;
                        end else begin
                            idx_q <= idx_q + 9'd1;
                        end
                    end
                end

                ST_EMIT_DATA: begin
                    if (!out_valid || out_ready) begin
                        out_valid <= 1'b1;
                        out_data  <= {out_im_q[idx_q[7:0]], out_re_q[idx_q[7:0]]};
                        out_last  <= (sym_q + 8'd1 == cfg_num_syms_i) && (idx_q + 9'd1 == n_fft_w);
                        out_tuser <= {1'b0, cfg_fft_size_i, 1'b0, sym_q[3:0]};
                        if (idx_q + 9'd1 == n_fft_w) begin
                            idx_q <= 9'd0;
                            if (sym_q + 8'd1 == cfg_num_syms_i) begin
                                state_q <= ST_IDLE;
                            end else begin
                                sym_q   <= sym_q + 8'd1;
                                state_q <= ST_LOAD;
                            end
                        end else begin
                            idx_q <= idx_q + 9'd1;
                        end
                    end
                end

                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
