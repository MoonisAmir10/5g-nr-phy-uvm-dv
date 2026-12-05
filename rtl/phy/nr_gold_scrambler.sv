// ============================================================================
// File: rtl/phy/nr_gold_scrambler.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: 3GPP TS 38.211 length-31 Gold sequence scrambler with N_c=1600
//              GF(2) fast-forward and bit-exact per-symbol re-init support.
// ============================================================================
module nr_gold_scrambler (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear_i,
    input  logic        start_slot_i,

    input  logic        cfg_scram_en_i,
    input  logic        cfg_reinit_sym_i,
    input  logic [1:0]  cfg_mod_order_i,
    input  logic [15:0] cfg_rnti_i,
    input  logic [9:0]  cfg_n_id_i,
    input  logic        cfg_cw_idx_i,
    input  logic [7:0]  cfg_num_rb_i,
    input  logic [7:0]  cfg_num_syms_i,
    input  logic [7:0]  cfg_dmrs_mask_i,

    // Byte stream input
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [7:0]  in_data,
    input  logic        in_last,

    // Scrambled byte stream output
    output logic        out_valid,
    input  logic        out_ready,
    output logic [7:0]  out_data,
    output logic        out_last
);
    import nr_phy_pkg::*;

    logic [30:0] x1_q, x2_q;
    logic [7:0]  sym_idx_q;
    logic [15:0] sym_bit_q;

    logic [30:0] c_init_comb;
    logic [30:0] init_x1_comb;
    logic [30:0] init_x2_comb;

    always_comb begin
`ifdef BUG_SCRAM_CINIT
        // Intentional DV mutation: flip LSB of N_ID inside c_init calculation
        c_init_comb = {cfg_rnti_i, cfg_cw_idx_i, 4'b0000, (cfg_n_id_i ^ 10'h001)};
`else
        c_init_comb = {cfg_rnti_i, cfg_cw_idx_i, 4'b0000, cfg_n_id_i};
`endif

`ifdef BUG_SCRAM_NC_OFF1
        // Intentional DV mutation: off-by-one N_c = 1599 instead of 1600
        init_x1_comb = X1_NC1599;
        init_x2_comb = gold_x2_nc1599(c_init_comb);
`else
        init_x1_comb = X1_NC1600;
        init_x2_comb = gold_x2_nc1600(c_init_comb);
`endif
    end

    function automatic logic [15:0] sym_bit_capacity(
        input logic [7:0] s_idx,
        input logic [7:0] num_rb,
        input logic [1:0] mod_order,
        input logic [7:0] dmrs_mask
    );
        logic        is_dmrs;
        logic [31:0] re_per_rb;
        is_dmrs   = (s_idx < 8'd8) && dmrs_mask[s_idx[2:0]];
        re_per_rb = is_dmrs ? 32'd6 : 32'd12;
        sym_bit_capacity = 16'(32'(num_rb) * re_per_rb * mod_bits_fn(mod_order));
    endfunction

    logic [7:0]  comb_out_byte;
    logic [30:0] comb_next_x1, comb_next_x2;
    logic [7:0]  comb_next_sym;
    logic [15:0] comb_next_sbit;

    always_comb begin
        logic [30:0] tx1, tx2;
        logic [7:0]  csym;
        logic [15:0] csbit;
        logic [15:0] cap;

        tx1   = x1_q;
        tx2   = x2_q;
        csym  = sym_idx_q;
        csbit = sym_bit_q;
        comb_out_byte = 8'd0;

        for (int b = 7; b >= 0; b--) begin
            cap = sym_bit_capacity(csym, cfg_num_rb_i, cfg_mod_order_i, cfg_dmrs_mask_i);
            if (cfg_reinit_sym_i && (csbit >= cap) && ((csym + 8'd1) < cfg_num_syms_i)) begin
                csym  = csym + 8'd1;
                csbit = 16'd0;
                tx1   = init_x1_comb;
                tx2   = init_x2_comb;
            end
            comb_out_byte[b] = in_data[b] ^ (cfg_scram_en_i ? (tx1[0] ^ tx2[0]) : 1'b0);
            tx1   = gold_step_x1(tx1);
            tx2   = gold_step_x2(tx2);
            csbit = csbit + 16'd1;
        end

        comb_next_x1   = tx1;
        comb_next_x2   = tx2;
        comb_next_sym  = csym;
        comb_next_sbit = csbit;
    end

    assign in_ready = (!out_valid || out_ready);

    always_ff @(posedge clk) begin
        if (!rst_n || clear_i) begin
            x1_q      <= 31'd0;
            x2_q      <= 31'd0;
            sym_idx_q <= 8'd0;
            sym_bit_q <= 16'd0;
            out_valid <= 1'b0;
            out_data  <= 8'd0;
            out_last  <= 1'b0;
        end else if (start_slot_i) begin
            x1_q      <= init_x1_comb;
            x2_q      <= init_x2_comb;
            sym_idx_q <= 8'd0;
            sym_bit_q <= 16'd0;
            out_valid <= 1'b0;
            out_data  <= 8'd0;
            out_last  <= 1'b0;
        end else begin
            if (out_valid && out_ready) begin
                out_valid <= 1'b0;
                out_last  <= 1'b0;
            end
            if (in_valid && in_ready) begin
                out_valid <= 1'b1;
                out_data  <= comb_out_byte;
                out_last  <= in_last;
                x1_q      <= comb_next_x1;
                x2_q      <= comb_next_x2;
                sym_idx_q <= comb_next_sym;
                sym_bit_q <= comb_next_sbit;
            end
        end
    end

endmodule
