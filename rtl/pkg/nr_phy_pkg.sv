// ============================================================================
// File: rtl/pkg/nr_phy_pkg.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter (nr_pdsch_tx_top)
// Description: Shared types, CSR definitions, 3GPP TS 38.211/38.212 constants,
//              Gold sequence fast-forward matrices, Q2.14 QAM PAM tables, and
//              Q1.15 quarter-wave twiddle functions.
// ============================================================================
package nr_phy_pkg;

    // ------------------------------------------------------------------------
    // Enums & Packed Configuration/Sample Types
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {
        MOD_QPSK   = 2'd0,
        MOD_QAM16  = 2'd1,
        MOD_QAM64  = 2'd2,
        MOD_QAM256 = 2'd3
    } mod_order_e;

    typedef enum logic [1:0] {
        FFT_64  = 2'd0,
        FFT_128 = 2'd1,
        FFT_256 = 2'd2,
        FFT_RSV = 2'd3
    } fft_size_e;

    typedef enum logic [2:0] {
        TAP_IQ_OUT   = 3'd0,
        TAP_CRC      = 3'd1,
        TAP_SCRAM    = 3'd2,
        TAP_QAM      = 3'd3,
        TAP_RE_GRID  = 3'd4
    } dbg_tap_e;

    typedef struct packed {
        logic signed [15:0] im;
        logic signed [15:0] re;
    } iq_sample_t;

    // Error status bits matching C++ validate_config()
    localparam logic [3:0] ERR_FFT_SIZE  = 4'b0001;
    localparam logic [3:0] ERR_RB_BOUNDS = 4'b0010;
    localparam logic [3:0] ERR_NUM_SYMS  = 4'b0100;
    localparam logic [3:0] ERR_TB_LEN    = 4'b1000;

    // IRQ bit indices
    localparam int IRQ_BIT_SLOT_DONE = 0;
    localparam int IRQ_BIT_CFG_ERR   = 1;
    localparam int IRQ_BIT_UNDERFLOW = 2;
    localparam int IRQ_BIT_OVERFLOW  = 3;

    // Hardware version '5G' 01.00
    localparam logic [31:0] HW_VERSION = 32'h3547_0100;

    // Gold x1 state after N_c = 1600 and N_c = 1599 shifts from x1_init = 1
    localparam logic [30:0] X1_NC1600 = 31'h5e485840;
    localparam logic [30:0] X1_NC1599 = 31'h3c90b081;

    // DM-RS QPSK amplitude in Q2.14 = round(16384 / sqrt(2))
    localparam logic signed [15:0] DMRS_AMP_Q214 = 16'sd11585;

    // ------------------------------------------------------------------------
    // Slot Geometry Helpers
    // ------------------------------------------------------------------------
    function automatic logic [31:0] mod_bits_fn(input logic [1:0] mod_order);
        case (mod_order)
            2'd0:    mod_bits_fn = 32'd2;
            2'd1:    mod_bits_fn = 32'd4;
            2'd2:    mod_bits_fn = 32'd6;
            default: mod_bits_fn = 32'd8;
        endcase
    endfunction

    function automatic logic [31:0] fft_bins_fn(input logic [1:0] fft_size);
        case (fft_size)
            2'd0:    fft_bins_fn = 32'd64;
            2'd1:    fft_bins_fn = 32'd128;
            2'd2:    fft_bins_fn = 32'd256;
            default: fft_bins_fn = 32'd64;
        endcase
    endfunction

    function automatic logic [31:0] fft_stages_fn(input logic [1:0] fft_size);
        case (fft_size)
            2'd0:    fft_stages_fn = 32'd6;
            2'd1:    fft_stages_fn = 32'd7;
            default: fft_stages_fn = 32'd8;
        endcase
    endfunction

    function automatic logic [31:0] max_rb_fn(input logic [1:0] fft_size);
        case (fft_size)
            2'd0:    max_rb_fn = 32'd4;
            2'd1:    max_rb_fn = 32'd8;
            2'd2:    max_rb_fn = 32'd16;
            default: max_rb_fn = 32'd4;
        endcase
    endfunction

    function automatic logic [31:0] cp_len_fn(
        input logic [1:0] fft_size,
        input logic       cp_type,
        input logic [3:0] sym_idx
    );
        if (cp_type) begin
            case (fft_size)
                2'd0:    cp_len_fn = 32'd16;
                2'd1:    cp_len_fn = 32'd32;
                default: cp_len_fn = 32'd64;
            endcase
        end else begin
            case (fft_size)
                2'd0:    cp_len_fn = (sym_idx == 4'd0) ? 32'd5  : 32'd4;
                2'd1:    cp_len_fn = (sym_idx == 4'd0) ? 32'd10 : 32'd9;
                default: cp_len_fn = (sym_idx == 4'd0) ? 32'd20 : 32'd18;
            endcase
        end
    endfunction

    function automatic logic [31:0] ifft_out_shift_fn(input logic [1:0] fft_size);
        ifft_out_shift_fn = (fft_size == 2'd0) ? 32'd5 : 32'd6;
    endfunction

    function automatic logic [31:0] crc_bytes_fn(
        input logic crc_type,
        input logic crc_bypass
    );
        // 0: CRC-24A (3 bytes), 1: CRC-16 (2 bytes) matching C++ CrcType enum
        crc_bytes_fn = crc_bypass ? 32'd0 : (crc_type ? 32'd2 : 32'd3);
    endfunction

    // Slot total data REs across all symbols (identical to C++ slot_data_re_count)
    function automatic logic [31:0] slot_data_res_fn(
        input logic [7:0] num_rb,
        input logic [7:0] num_syms,
        input logic [7:0] dmrs_sym_mask
    );
        logic [31:0] total;
        total = 32'd0;
        for (int s = 0; s < 14; s++) begin
            if (s < 32'(num_syms)) begin
                if ((s < 8) && dmrs_sym_mask[s]) begin
                    total = total + (32'(num_rb) * 32'd6);
                end else begin
                    total = total + (32'(num_rb) * 32'd12);
                end
            end
        end
        slot_data_res_fn = total;
    endfunction

    // Validate slot config (exact match to C++ validate_config)
    function automatic logic [3:0] validate_cfg_fn(
        input logic [1:0]  mod_order,
        input logic [1:0]  fft_size,
        input logic        crc_type,
        input logic        crc_bypass,
        input logic [11:0] tb_len_bytes,
        input logic [7:0]  start_rb,
        input logic [7:0]  num_rb,
        input logic [7:0]  num_syms,
        input logic [7:0]  dmrs_sym_mask
    );
        logic [3:0]  err;
        logic [31:0] n_rb_max;
        logic [31:0] rb_sum;
        logic [31:0] avail_bits;
        logic [31:0] total_tx_bits;
        logic [31:0] data_res;
        logic [31:0] c_bytes;

        err = 4'b0000;
        if (fft_size > 2'd2) begin
            err[0] = 1'b1;
        end

        n_rb_max = max_rb_fn(fft_size);
        rb_sum   = 32'(start_rb) + 32'(num_rb);
        if ((num_rb == 8'd0) || (rb_sum > n_rb_max)) begin
            err[1] = 1'b1;
        end

        if ((num_syms == 8'd0) || (num_syms > 8'd14)) begin
            err[2] = 1'b1;
        end

        c_bytes = crc_bytes_fn(crc_type, crc_bypass);
        total_tx_bits = (32'(tb_len_bytes) + c_bytes) * 32'd8;
        if (err[2:0] != 3'b000) begin
            avail_bits = 32'd0;
        end else begin
            data_res   = slot_data_res_fn(num_rb, num_syms, dmrs_sym_mask);
            avail_bits = data_res * mod_bits_fn(mod_order);
        end

        if ((tb_len_bytes == 12'd0) || (total_tx_bits > avail_bits)) begin
            err[3] = 1'b1;
        end

        validate_cfg_fn = err;
    endfunction

    // ------------------------------------------------------------------------
    // Gold Sequence GF(2) Fast-Forward Matrices (N_c = 1600 and N_c = 1599)
    // ------------------------------------------------------------------------
    function automatic logic [30:0] gold_x2_nc1600(input logic [30:0] init);
        logic [30:0] s;
        s[ 0] = ^(init & 31'h0099110e);
        s[ 1] = ^(init & 31'h0132221c);
        s[ 2] = ^(init & 31'h02644438);
        s[ 3] = ^(init & 31'h04c88870);
        s[ 4] = ^(init & 31'h099110e0);
        s[ 5] = ^(init & 31'h132221c0);
        s[ 6] = ^(init & 31'h26444380);
        s[ 7] = ^(init & 31'h4c888700);
        s[ 8] = ^(init & 31'h19110e0f);
        s[ 9] = ^(init & 31'h32221c1e);
        s[10] = ^(init & 31'h6444383c);
        s[11] = ^(init & 31'h48887077);
        s[12] = ^(init & 31'h1110e0e1);
        s[13] = ^(init & 31'h2221c1c2);
        s[14] = ^(init & 31'h44438384);
        s[15] = ^(init & 31'h08870707);
        s[16] = ^(init & 31'h110e0e0e);
        s[17] = ^(init & 31'h221c1c1c);
        s[18] = ^(init & 31'h44383838);
        s[19] = ^(init & 31'h0870707f);
        s[20] = ^(init & 31'h10e0e0fe);
        s[21] = ^(init & 31'h21c1c1fc);
        s[22] = ^(init & 31'h438383f8);
        s[23] = ^(init & 31'h070707ff);
        s[24] = ^(init & 31'h0e0e0ffe);
        s[25] = ^(init & 31'h1c1c1ffc);
        s[26] = ^(init & 31'h38383ff8);
        s[27] = ^(init & 31'h70707ff0);
        s[28] = ^(init & 31'h60e0ffef);
        s[29] = ^(init & 31'h41c1ffd1);
        s[30] = ^(init & 31'h0383ffad);
        gold_x2_nc1600 = s;
    endfunction

    function automatic logic [30:0] gold_x2_nc1599(input logic [30:0] init);
        logic [30:0] s;
        s[ 0] = ^(init & 31'h004c8887);
        s[ 1] = ^(init & 31'h0099110e);
        s[ 2] = ^(init & 31'h0132221c);
        s[ 3] = ^(init & 31'h02644438);
        s[ 4] = ^(init & 31'h04c88870);
        s[ 5] = ^(init & 31'h099110e0);
        s[ 6] = ^(init & 31'h132221c0);
        s[ 7] = ^(init & 31'h26444380);
        s[ 8] = ^(init & 31'h4c888700);
        s[ 9] = ^(init & 31'h19110e0f);
        s[10] = ^(init & 31'h32221c1e);
        s[11] = ^(init & 31'h6444383c);
        s[12] = ^(init & 31'h48887077);
        s[13] = ^(init & 31'h1110e0e1);
        s[14] = ^(init & 31'h2221c1c2);
        s[15] = ^(init & 31'h44438384);
        s[16] = ^(init & 31'h08870707);
        s[17] = ^(init & 31'h110e0e0e);
        s[18] = ^(init & 31'h221c1c1c);
        s[19] = ^(init & 31'h44383838);
        s[20] = ^(init & 31'h0870707f);
        s[21] = ^(init & 31'h10e0e0fe);
        s[22] = ^(init & 31'h21c1c1fc);
        s[23] = ^(init & 31'h438383f8);
        s[24] = ^(init & 31'h070707ff);
        s[25] = ^(init & 31'h0e0e0ffe);
        s[26] = ^(init & 31'h1c1c1ffc);
        s[27] = ^(init & 31'h38383ff8);
        s[28] = ^(init & 31'h70707ff0);
        s[29] = ^(init & 31'h60e0ffef);
        s[30] = ^(init & 31'h41c1ffd1);
        gold_x2_nc1599 = s;
    endfunction

    function automatic logic [30:0] gold_step_x1(input logic [30:0] x1);
        logic nb;
        nb = x1[3] ^ x1[0];
        gold_step_x1 = {nb, x1[30:1]};
    endfunction

    function automatic logic [30:0] gold_step_x2(input logic [30:0] x2);
        logic nb;
        nb = x2[3] ^ x2[2] ^ x2[1] ^ x2[0];
        gold_step_x2 = {nb, x2[30:1]};
    endfunction

    // ------------------------------------------------------------------------
    // Gray QAM Q2.14 Axis Mapper (exact match to C++ std::lround)
    // ------------------------------------------------------------------------
    function automatic logic signed [15:0] qam_axis_q214(
        input logic [1:0] mod_order,
        input logic       b0,
        input logic       b2,
        input logic       b4,
        input logic       b6,
        input logic       bug_256_scale
    );
        int signed s0;
        int signed s2;
        int signed s4;
        int signed s6;
        int signed amp_idx;
        logic signed [15:0] mag;

        s0 = b0 ? -1 : 1;
        s2 = b2 ? -1 : 1;
        s4 = b4 ? -1 : 1;
        s6 = b6 ? -1 : 1;

        case (mod_order)
            2'd0: begin // QPSK
                qam_axis_q214 = b0 ? -16'sd11585 : 16'sd11585;
            end
            2'd1: begin // 16-QAM: mag = 2 - s2 in {1, 3}
                amp_idx = 2 - s2;
                mag = (amp_idx == 1) ? 16'sd5181 : 16'sd15543;
                qam_axis_q214 = (s0 < 0) ? -mag : mag;
            end
            2'd2: begin // 64-QAM: mag = 4 - s2*(2 - s4) in {1, 3, 5, 7}
                amp_idx = 4 - (s2 * (2 - s4));
                case (amp_idx)
                    1:       mag = 16'sd2528;
                    3:       mag = 16'sd7584;
                    5:       mag = 16'sd12641;
                    default: mag = 16'sd17697;
                endcase
                qam_axis_q214 = (s0 < 0) ? -mag : mag;
            end
            default: begin // 256-QAM: mag = 8 - s2*(4 - s4*(2 - s6)) in {1,3,5,7,9,11,13,15}
                amp_idx = 8 - (s2 * (4 - (s4 * (2 - s6))));
                case (amp_idx)
                    1:       mag = 16'sd1257;
                    3:       mag = 16'sd3770;
                    5:       mag = 16'sd6283;
                    7:       mag = 16'sd8796;
                    9:       mag = 16'sd11309;
                    11:      mag = 16'sd13823;
                    13:      mag = 16'sd16336;
                    default: mag = 16'sd18849;
                endcase
                if (bug_256_scale) begin
                    mag = mag >>> 1;
                end
                qam_axis_q214 = (s0 < 0) ? -mag : mag;
            end
        endcase
    endfunction

    // ------------------------------------------------------------------------
    // Symmetric Fixed-Point Rounding Toward +-Inf & Q1.15 Quarter-Wave LUT
    // ------------------------------------------------------------------------
    function automatic logic signed [47:0] round_shift_pos_i48(
        input logic signed [47:0] v,
        input logic [31:0]        shift
    );
        logic signed [47:0] half_val;
        logic signed [47:0] mag;
        if (shift == 32'd0) begin
            round_shift_pos_i48 = v;
        end else begin
            half_val = 48'sd1 <<< (shift - 32'd1);
            if (v >= 48'sd0) begin
                round_shift_pos_i48 = (v + half_val) >>> shift;
            end else begin
                mag = (-v + half_val) >>> shift;
                round_shift_pos_i48 = -mag;
            end
        end
    endfunction

    function automatic logic signed [15:0] cos_q15_quarter(input logic [6:0] k);
        case (k)
            7'd0:  cos_q15_quarter = 16'sd32767;
            7'd1:  cos_q15_quarter = 16'sd32757;
            7'd2:  cos_q15_quarter = 16'sd32728;
            7'd3:  cos_q15_quarter = 16'sd32678;
            7'd4:  cos_q15_quarter = 16'sd32609;
            7'd5:  cos_q15_quarter = 16'sd32521;
            7'd6:  cos_q15_quarter = 16'sd32412;
            7'd7:  cos_q15_quarter = 16'sd32285;
            7'd8:  cos_q15_quarter = 16'sd32137;
            7'd9:  cos_q15_quarter = 16'sd31971;
            7'd10: cos_q15_quarter = 16'sd31785;
            7'd11: cos_q15_quarter = 16'sd31580;
            7'd12: cos_q15_quarter = 16'sd31356;
            7'd13: cos_q15_quarter = 16'sd31113;
            7'd14: cos_q15_quarter = 16'sd30852;
            7'd15: cos_q15_quarter = 16'sd30571;
            7'd16: cos_q15_quarter = 16'sd30273;
            7'd17: cos_q15_quarter = 16'sd29956;
            7'd18: cos_q15_quarter = 16'sd29621;
            7'd19: cos_q15_quarter = 16'sd29268;
            7'd20: cos_q15_quarter = 16'sd28898;
            7'd21: cos_q15_quarter = 16'sd28510;
            7'd22: cos_q15_quarter = 16'sd28105;
            7'd23: cos_q15_quarter = 16'sd27683;
            7'd24: cos_q15_quarter = 16'sd27245;
            7'd25: cos_q15_quarter = 16'sd26790;
            7'd26: cos_q15_quarter = 16'sd26319;
            7'd27: cos_q15_quarter = 16'sd25832;
            7'd28: cos_q15_quarter = 16'sd25329;
            7'd29: cos_q15_quarter = 16'sd24811;
            7'd30: cos_q15_quarter = 16'sd24279;
            7'd31: cos_q15_quarter = 16'sd23731;
            7'd32: cos_q15_quarter = 16'sd23170;
            7'd33: cos_q15_quarter = 16'sd22594;
            7'd34: cos_q15_quarter = 16'sd22005;
            7'd35: cos_q15_quarter = 16'sd21403;
            7'd36: cos_q15_quarter = 16'sd20787;
            7'd37: cos_q15_quarter = 16'sd20159;
            7'd38: cos_q15_quarter = 16'sd19519;
            7'd39: cos_q15_quarter = 16'sd18868;
            7'd40: cos_q15_quarter = 16'sd18204;
            7'd41: cos_q15_quarter = 16'sd17530;
            7'd42: cos_q15_quarter = 16'sd16846;
            7'd43: cos_q15_quarter = 16'sd16151;
            7'd44: cos_q15_quarter = 16'sd15446;
            7'd45: cos_q15_quarter = 16'sd14732;
            7'd46: cos_q15_quarter = 16'sd14010;
            7'd47: cos_q15_quarter = 16'sd13279;
            7'd48: cos_q15_quarter = 16'sd12539;
            7'd49: cos_q15_quarter = 16'sd11793;
            7'd50: cos_q15_quarter = 16'sd11039;
            7'd51: cos_q15_quarter = 16'sd10278;
            7'd52: cos_q15_quarter = 16'sd9512;
            7'd53: cos_q15_quarter = 16'sd8739;
            7'd54: cos_q15_quarter = 16'sd7962;
            7'd55: cos_q15_quarter = 16'sd7179;
            7'd56: cos_q15_quarter = 16'sd6393;
            7'd57: cos_q15_quarter = 16'sd5602;
            7'd58: cos_q15_quarter = 16'sd4808;
            7'd59: cos_q15_quarter = 16'sd4011;
            7'd60: cos_q15_quarter = 16'sd3212;
            7'd61: cos_q15_quarter = 16'sd2410;
            7'd62: cos_q15_quarter = 16'sd1608;
            7'd63: cos_q15_quarter = 16'sd804;
            default: cos_q15_quarter = 16'sd0;
        endcase
    endfunction

    function automatic logic signed [15:0] tw_re_q15(input logic [6:0] idx);
        if (idx <= 7'd64) begin
            tw_re_q15 = cos_q15_quarter(idx);
        end else begin
            tw_re_q15 = -cos_q15_quarter(7'(8'd128 - {1'b0, idx}));
        end
    endfunction

    function automatic logic signed [15:0] tw_im_q15(input logic [6:0] idx);
        if (idx <= 7'd64) begin
            tw_im_q15 = cos_q15_quarter(7'd64 - idx);
        end else begin
            tw_im_q15 = cos_q15_quarter(idx - 7'd64);
        end
    endfunction

endpackage
