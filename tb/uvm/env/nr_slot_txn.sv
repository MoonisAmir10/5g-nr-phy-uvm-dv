// ============================================================================
// File: tb/uvm/env/nr_slot_txn.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Constrained-random 3GPP PDSCH slot descriptor, payload,
//              predicted DPI-C golden words/TUSER/EVM, and coverage event flags.
// ============================================================================
class nr_slot_txn extends uvm_sequence_item;
    rand bit [1:0]  mod_order;
    rand bit [1:0]  fft_size;
    rand bit        cp_type;
    rand bit        crc_type;
    rand bit        crc_bypass;
    rand bit        scram_en;
    rand bit        scram_reinit_sym;
    rand bit [11:0] tb_len_bytes;
    rand bit [15:0] rnti;
    rand bit [9:0]  n_id;
    rand bit        cw_idx;
    rand bit [7:0]  start_rb;
    rand bit [7:0]  num_rb;
    rand bit [7:0]  num_syms;
    rand bit [7:0]  dmrs_sym_mask;
    rand bit [2:0]  dbg_tap_sel;
    bit             loopback_bypass;

    // Traffic/stall profile metadata
    rand int unsigned stall_profile;
    rand int unsigned tx_idle_pct;

    // Transport block payload & golden reference expectations
    byte unsigned   tb_bytes[$];
    logic [31:0]    exp_words[$];
    logic [7:0]     exp_tusers[$];
    int unsigned    exp_word_cnt;
    real            ref_evm_pct;
    int unsigned    ref_clip_cnt;
    bit             expect_underflow_drain;

    // Event flags for coverage collector
    bit             is_cov_event_only;
    bit             ev_cfg_err_fft;
    bit             ev_cfg_err_rb;
    bit             ev_cfg_err_syms;
    bit             ev_cfg_err_len;
    bit             ev_underflow;
    bit             ev_overflow;
    bit             ev_soft_rst_midslot;
    bit             ev_loopback_bypass;
    bit             ev_start_while_busy;
    bit             ev_slverr_unmapped;

    function int unsigned max_rbs_for_fft(bit [1:0] f);
        case (f)
            2'd0:    return 4;
            2'd1:    return 8;
            default: return 16;
        endcase
    endfunction

    function int unsigned calc_data_res();
        int unsigned tot = 0;
        for (int s = 0; s < int'(num_syms); s++) begin
            int re_prb = ((s < 8) && dmrs_sym_mask[s]) ? 6 : 12;
            tot += int'(num_rb) * re_prb;
        end
        return tot;
    endfunction

    constraint c_valid_3gpp {
        fft_size inside {[0:2]};
        mod_order inside {[0:3]};
        soft dbg_tap_sel == 3'd0;
        soft stall_profile inside {[0:2]};
        soft tx_idle_pct inside {0, 10};

        (fft_size == 2'd0) -> (start_rb < 8'd4  && num_rb inside {[1:4]}  && (int'(start_rb) + int'(num_rb) <= 4));
        (fft_size == 2'd1) -> (start_rb < 8'd8  && num_rb inside {[1:8]}  && (int'(start_rb) + int'(num_rb) <= 8));
        (fft_size == 2'd2) -> (start_rb < 8'd16 && num_rb inside {[1:16]} && (int'(start_rb) + int'(num_rb) <= 16));

        num_syms inside {[2:6]};

        // Bound TB length well inside slot capacity across random DM-RS masks & CRC choices
        tb_len_bytes >= 12'd4;
        ((int'(tb_len_bytes) + 3) * 8) <= (int'(num_rb) * 6 * int'(num_syms) * ((int'(mod_order) + 1) * 2));
    }

    `uvm_object_utils_begin(nr_slot_txn)
        `uvm_field_int(mod_order,        UVM_ALL_ON)
        `uvm_field_int(fft_size,         UVM_ALL_ON)
        `uvm_field_int(cp_type,          UVM_ALL_ON)
        `uvm_field_int(crc_type,         UVM_ALL_ON)
        `uvm_field_int(crc_bypass,       UVM_ALL_ON)
        `uvm_field_int(scram_en,         UVM_ALL_ON)
        `uvm_field_int(scram_reinit_sym, UVM_ALL_ON)
        `uvm_field_int(tb_len_bytes,     UVM_ALL_ON)
        `uvm_field_int(rnti,             UVM_ALL_ON)
        `uvm_field_int(n_id,             UVM_ALL_ON)
        `uvm_field_int(cw_idx,           UVM_ALL_ON)
        `uvm_field_int(start_rb,         UVM_ALL_ON)
        `uvm_field_int(num_rb,           UVM_ALL_ON)
        `uvm_field_int(num_syms,         UVM_ALL_ON)
        `uvm_field_int(dmrs_sym_mask,    UVM_ALL_ON)
        `uvm_field_int(dbg_tap_sel,      UVM_ALL_ON)
        `uvm_field_int(loopback_bypass,  UVM_ALL_ON)
    `uvm_object_utils_end

    function new(string name = "nr_slot_txn");
        super.new(name);
    endfunction

    function void gen_random_payload();
        tb_bytes.delete();
        for (int i = 0; i < int'(tb_len_bytes); i++) begin
            tb_bytes.push_back(byte'($urandom_range(0, 255)));
        end
    endfunction
endclass
