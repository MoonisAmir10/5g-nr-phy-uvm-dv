// ============================================================================
// File: rtl/phy/nr_qam_mapper.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: 3GPP TS 38.211 Gray-coded QPSK / 16-QAM / 64-QAM / 256-QAM
//              mapper producing Q2.14 complex symbols {im[15:0], re[15:0]}.
// ============================================================================
module nr_qam_mapper (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear_i,
    input  logic        start_slot_i,

    input  logic [1:0]  cfg_mod_order_i,
    input  logic [7:0]  cfg_num_rb_i,
    input  logic [7:0]  cfg_num_syms_i,
    input  logic [7:0]  cfg_dmrs_mask_i,

    // Scrambled byte stream input
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [7:0]  in_data,
    input  logic        in_last,

    // Q2.14 QAM complex symbol stream output
    output logic        out_valid,
    input  logic        out_ready,
    output logic [31:0] out_data,
    output logic        out_last
);
    import nr_phy_pkg::*;

`ifdef BUG_QAM256_SCALE
    localparam logic BUG_SCALE = 1'b1;
`else
    localparam logic BUG_SCALE = 1'b0;
`endif

    logic        active_q;
    logic        eof_q;
    logic [15:0] bit_buf_q;
    logic [4:0]  bit_cnt_q;
    logic [15:0] sym_cnt_q;
    logic [15:0] total_syms_q;

    logic [4:0]  qm_bits;
    assign qm_bits = 5'(mod_bits_fn(cfg_mod_order_i));

    // Only accept upstream bytes while slot is active, not yet at EOF, and buffer fits +8 bits
    assign in_ready = active_q && !eof_q && (bit_cnt_q <= 5'd8);

    logic can_emit;
    assign can_emit = active_q && (sym_cnt_q < total_syms_q) && (!out_valid || out_ready) &&
                      ((bit_cnt_q >= qm_bits) || eof_q);

    logic signed [15:0] map_re, map_im;
    always_comb begin
        map_re = qam_axis_q214(
            cfg_mod_order_i,
            bit_buf_q[15], bit_buf_q[13], bit_buf_q[11], bit_buf_q[9],
            BUG_SCALE
        );
        map_im = qam_axis_q214(
            cfg_mod_order_i,
            bit_buf_q[14], bit_buf_q[12], bit_buf_q[10], bit_buf_q[8],
            BUG_SCALE
        );
    end

    logic [15:0] buf_next;
    logic [4:0]  cnt_next;
    logic        accept_in;

    assign accept_in = in_valid && in_ready;

    always_comb begin
        buf_next = bit_buf_q;
        cnt_next = bit_cnt_q;

        if (can_emit) begin
            buf_next = buf_next << qm_bits;
            cnt_next = (cnt_next >= qm_bits) ? (cnt_next - qm_bits) : 5'd0;
        end

        if (accept_in) begin
            buf_next = buf_next | (({8'd0, in_data} << 8) >> cnt_next);
            cnt_next = cnt_next + 5'd8;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n || clear_i) begin
            active_q     <= 1'b0;
            eof_q        <= 1'b0;
            bit_buf_q    <= 16'd0;
            bit_cnt_q    <= 5'd0;
            sym_cnt_q    <= 16'd0;
            total_syms_q <= 16'd0;
            out_valid    <= 1'b0;
            out_data     <= 32'd0;
            out_last     <= 1'b0;
        end else if (start_slot_i) begin
            active_q     <= 1'b1;
            eof_q        <= 1'b0;
            bit_buf_q    <= 16'd0;
            bit_cnt_q    <= 5'd0;
            sym_cnt_q    <= 16'd0;
            total_syms_q <= 16'(slot_data_res_fn(cfg_num_rb_i, cfg_num_syms_i, cfg_dmrs_mask_i));
            out_valid    <= 1'b0;
            out_data     <= 32'd0;
            out_last     <= 1'b0;
        end else begin
            if (out_valid && out_ready) begin
                out_valid <= 1'b0;
                out_last  <= 1'b0;
            end

            bit_buf_q <= buf_next;
            bit_cnt_q <= cnt_next;

            if (accept_in && in_last) begin
                eof_q <= 1'b1;
            end

            if (can_emit) begin
                out_valid <= 1'b1;
                out_data  <= {map_im, map_re};
                out_last  <= (sym_cnt_q + 16'd1 == total_syms_q);
                sym_cnt_q <= sym_cnt_q + 16'd1;
                if (sym_cnt_q + 16'd1 == total_syms_q) begin
                    active_q <= 1'b0;
                end
            end
        end
    end

endmodule
