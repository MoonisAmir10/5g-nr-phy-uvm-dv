// ============================================================================
// File: rtl/phy/nr_crc_gen.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: 3GPP TS 38.212 byte-parallel CRC-24A (0x864CFB) and CRC-16
//              (0x1021) generator with optional bypass and AXI4-Stream backpressure.
// ============================================================================
module nr_crc_gen (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clear_i,
    input  logic       start_slot_i,

    input  logic       cfg_crc_type_i,   // 0: CRC-24A, 1: CRC-16 (matches C++ CrcType)
    input  logic       cfg_crc_bypass_i, // 1: bypass CRC append

    // Byte stream input
    input  logic       in_valid,
    output logic       in_ready,
    input  logic [7:0] in_data,
    input  logic       in_last,

    // Byte stream output (TB bytes + MSB-first CRC bytes)
    output logic       out_valid,
    input  logic       out_ready,
    output logic [7:0] out_data,
    output logic       out_last,

    output logic       active_o
);
`ifdef BUG_CRC_POLY
    // Intentional DV mutation: corrupted CRC-24A and CRC-16 generator polynomials
    localparam logic [23:0] POLY24A = 24'h864CF9;
    localparam logic [15:0] POLY16  = 16'h1023;
`else
    localparam logic [23:0] POLY24A = 24'h864CFB;
    localparam logic [15:0] POLY16  = 16'h1021;
`endif

    typedef enum logic [1:0] {
        ST_PASS   = 2'd0,
        ST_APPEND = 2'd1
    } crc_state_e;

    crc_state_e  state_q;
    logic [23:0] crc24_q;
    logic [15:0] crc16_q;
    logic [1:0]  append_idx_q;
    logic [1:0]  append_total_q;

    function automatic logic [23:0] step_crc24_byte(
        input logic [23:0] reg_in,
        input logic [7:0]  data_byte
    );
        logic [23:0] c;
        logic        fb;
        c = reg_in;
        for (int b = 7; b >= 0; b--) begin
            fb = c[23] ^ data_byte[b];
            c  = {c[22:0], 1'b0} ^ (fb ? POLY24A : 24'd0);
        end
        step_crc24_byte = c;
    endfunction

    function automatic logic [15:0] step_crc16_byte(
        input logic [15:0] reg_in,
        input logic [7:0]  data_byte
    );
        logic [15:0] c;
        logic        fb;
        c = reg_in;
        for (int b = 7; b >= 0; b--) begin
            fb = c[15] ^ data_byte[b];
            c  = {c[14:0], 1'b0} ^ (fb ? POLY16 : 16'd0);
        end
        step_crc16_byte = c;
    endfunction

    logic [23:0] next_crc24;
    logic [15:0] next_crc16;

    always_comb begin
        next_crc24 = step_crc24_byte(crc24_q, in_data);
        next_crc16 = step_crc16_byte(crc16_q, in_data);
    end

    assign active_o = (state_q == ST_APPEND) || out_valid;
    assign in_ready = (state_q == ST_PASS) && (!out_valid || out_ready);

    always_ff @(posedge clk) begin
        if (!rst_n || clear_i) begin
            state_q        <= ST_PASS;
            crc24_q        <= 24'd0;
            crc16_q        <= 16'd0;
            append_idx_q   <= 2'd0;
            append_total_q <= 2'd0;
            out_valid      <= 1'b0;
            out_data       <= 8'd0;
            out_last       <= 1'b0;
        end else if (start_slot_i) begin
            state_q        <= ST_PASS;
            crc24_q        <= 24'd0;
            crc16_q        <= 16'd0;
            append_idx_q   <= 2'd0;
            append_total_q <= 2'd0;
            out_valid      <= 1'b0;
            out_data       <= 8'd0;
            out_last       <= 1'b0;
        end else begin
            // Clear consumed output if downstream is ready and no producer replaces it below
            if (out_valid && out_ready) begin
                out_valid <= 1'b0;
                out_last  <= 1'b0;
            end

            case (state_q)
                ST_PASS: begin
                    if (in_valid && in_ready) begin
                        out_valid <= 1'b1;
                        out_data  <= in_data;
                        out_last  <= cfg_crc_bypass_i ? in_last : 1'b0;

                        crc24_q   <= next_crc24;
                        crc16_q   <= next_crc16;

                        if (in_last && !cfg_crc_bypass_i) begin
                            state_q        <= ST_APPEND;
                            append_idx_q   <= 2'd0;
                            append_total_q <= cfg_crc_type_i ? 2'd2 : 2'd3;
                        end
                    end
                end

                ST_APPEND: begin
                    if (!out_valid || out_ready) begin
                        out_valid <= 1'b1;
                        if (!cfg_crc_type_i) begin
                            case (append_idx_q)
                                2'd0:    out_data <= crc24_q[23:16];
                                2'd1:    out_data <= crc24_q[15:8];
                                default: out_data <= crc24_q[7:0];
                            endcase
                        end else begin
                            out_data <= (append_idx_q == 2'd0) ? crc16_q[15:8] : crc16_q[7:0];
                        end

                        if ({1'b0, append_idx_q} + 3'd1 == {1'b0, append_total_q}) begin
                            out_last     <= 1'b1;
                            state_q      <= ST_PASS;
                            crc24_q      <= 24'd0;
                            crc16_q      <= 16'd0;
                            append_idx_q <= 2'd0;
                        end else begin
                            out_last     <= 1'b0;
                            append_idx_q <= append_idx_q + 2'd1;
                        end
                    end
                end

                default: state_q <= ST_PASS;
            endcase
        end
    end

endmodule
