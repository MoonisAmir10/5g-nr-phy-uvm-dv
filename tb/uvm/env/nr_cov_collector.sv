// ============================================================================
// File: tb/uvm/env/nr_cov_collector.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM functional coverage subscriber implementing PHY numerology
//              cross-coverage (cg_phy_slot) and error/corner tracking (cg_err_events).
// ============================================================================
class nr_cov_collector extends uvm_subscriber #(nr_slot_txn);
    `uvm_component_utils(nr_cov_collector)

    nr_slot_txn cur_t;
    bit [1:0]   cov_rb_cat;
    bit [1:0]   cov_dmrs_cat;
    bit [1:0]   cov_crc_cat;

    covergroup cg_phy_slot;
        cp_mod_order: coverpoint cur_t.mod_order {
            bins qpsk   = {2'd0};
            bins qam16  = {2'd1};
            bins qam64  = {2'd2};
            bins qam256 = {2'd3};
        }
        cp_fft_size: coverpoint cur_t.fft_size {
            bins fft64  = {2'd0};
            bins fft128 = {2'd1};
            bins fft256 = {2'd2};
        }
        cp_cp_type: coverpoint cur_t.cp_type {
            bins normal   = {1'b0};
            bins extended = {1'b1};
        }
        cp_crc_cfg: coverpoint cov_crc_cat {
            bins crc24a = {2'd0};
            bins crc16  = {2'd1};
            bins bypass = {2'd2};
        }
        cp_scram_en: coverpoint cur_t.scram_en {
            bins off = {1'b0};
            bins on  = {1'b1};
        }
        cp_reinit_sym: coverpoint cur_t.scram_reinit_sym {
            bins continuous = {1'b0};
            bins per_sym    = {1'b1};
        }
        cp_rb_alloc: coverpoint cov_rb_cat {
            bins min_1rb    = {2'd0};
            bins partial_rb = {2'd1};
            bins max_rb     = {2'd2};
        }
        cp_dmrs_mode: coverpoint cov_dmrs_cat {
            bins no_dmrs     = {2'd0};
            bins single_dmrs = {2'd1};
            bins multi_dmrs  = {2'd2};
        }
        cp_stall_profile: coverpoint cur_t.stall_profile {
            bins none  = {0};
            bins light = {1};
            bins heavy = {2};
        }
        cp_dbg_tap: coverpoint cur_t.dbg_tap_sel {
            bins iq_out  = {3'd0};
            bins crc     = {3'd1};
            bins scram   = {3'd2};
            bins qam     = {3'd3};
            bins re_grid = {3'd4};
        }

        cx_mod_fft_cp: cross cp_mod_order, cp_fft_size, cp_cp_type;
        cx_mod_stall:  cross cp_mod_order, cp_stall_profile;
        cx_crc_scram:  cross cp_crc_cfg, cp_scram_en;
    endgroup

    covergroup cg_err_events;
        cp_err_fft:        coverpoint cur_t.ev_cfg_err_fft    { bins hit = {1'b1}; }
        cp_err_rb:         coverpoint cur_t.ev_cfg_err_rb     { bins hit = {1'b1}; }
        cp_err_syms:       coverpoint cur_t.ev_cfg_err_syms   { bins hit = {1'b1}; }
        cp_err_len:        coverpoint cur_t.ev_cfg_err_len    { bins hit = {1'b1}; }
        cp_underflow:      coverpoint cur_t.ev_underflow      { bins hit = {1'b1}; }
        cp_overflow:       coverpoint cur_t.ev_overflow       { bins hit = {1'b1}; }
        cp_soft_rst:       coverpoint cur_t.ev_soft_rst_midslot { bins hit = {1'b1}; }
        cp_loopback:       coverpoint cur_t.ev_loopback_bypass  { bins hit = {1'b1}; }
        cp_start_busy:     coverpoint cur_t.ev_start_while_busy { bins hit = {1'b1}; }
        cp_slverr:         coverpoint cur_t.ev_slverr_unmapped  { bins hit = {1'b1}; }
    endgroup

    function new(string name = "nr_cov_collector", uvm_component parent = null);
        super.new(name, parent);
        cg_phy_slot   = new();
        cg_err_events = new();
    endfunction

    function void write(nr_slot_txn t);
        this.cur_t = t;
        if (!t.is_cov_event_only && !t.loopback_bypass && !t.expect_underflow_drain) begin
            int unsigned max_r = t.max_rbs_for_fft(t.fft_size);
            int unsigned dm_cnt = $countones(t.dmrs_sym_mask);

            if (t.num_rb <= 1)         cov_rb_cat = 2'd0;
            else if (t.num_rb >= max_r) cov_rb_cat = 2'd2;
            else                       cov_rb_cat = 2'd1;

            if (dm_cnt == 0)      cov_dmrs_cat = 2'd0;
            else if (dm_cnt == 1) cov_dmrs_cat = 2'd1;
            else                  cov_dmrs_cat = 2'd2;

            if (t.crc_bypass)  cov_crc_cat = 2'd2;
            else               cov_crc_cat = {1'b0, t.crc_type};

            cg_phy_slot.sample();
        end
        if (t.ev_cfg_err_fft || t.ev_cfg_err_rb || t.ev_cfg_err_syms ||
            t.ev_cfg_err_len || t.ev_underflow || t.ev_overflow ||
            t.ev_soft_rst_midslot || t.ev_loopback_bypass ||
            t.ev_start_while_busy || t.ev_slverr_unmapped) begin
            cg_err_events.sample();
        end
    endfunction

    function void report_phase(uvm_phase phase);
        super.report_phase(phase);
        `uvm_info("COV_SUMMARY", $sformatf("Functional Coverage: cg_phy_slot=%0.2f%% cg_err_events=%0.2f%%",
                                           cg_phy_slot.get_inst_coverage(),
                                           cg_err_events.get_inst_coverage()), UVM_LOW)
    endfunction
endclass
