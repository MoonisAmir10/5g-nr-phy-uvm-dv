// ============================================================================
// File: tb/uvm/seq/nr_vseqs.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Layered UVM virtual sequences covering RAL verification,
//              stage-tap & 24-mode directed PHY sweeps, constrained-random
//              stress + mid-slot SOFT_RST, and UVM-callback error corners.
// ============================================================================

// Callback subclass used by error-corner virtual sequence to corrupt AXI4-S TB
class axis_err_inject_cb extends axis_driver_cb;
    `uvm_object_utils(axis_err_inject_cb)

    typedef enum int {
        ERR_NONE      = 0,
        ERR_UNDERFLOW = 1,
        ERR_OVERFLOW  = 2
    } err_mode_e;

    err_mode_e mode = ERR_NONE;

    function new(string name = "axis_err_inject_cb");
        super.new(name);
    endfunction

    virtual function void pre_drive_pkt(axis_seq_item item);
        if (mode == ERR_UNDERFLOW) begin
            // Truncate TB packet cleanly after 1 beat (4 bytes) so TLAST fires early
            if (item.words.size() > 1) begin
                logic [31:0] first_w = item.words[0];
                item.words.delete();
                item.keeps.delete();
                item.tusers.delete();
                item.words.push_back(first_w);
                item.keeps.push_back(4'hF);
                item.tusers.push_back(8'd0);
            end
        end else if (mode == ERR_OVERFLOW) begin
            // Append an extra 32-bit beat beyond configured tb_len_bytes
            item.words.push_back(32'hDEAD_BEEF);
            item.keeps.push_back(4'hF);
            item.tusers.push_back(8'd0);
        end
    endfunction
endclass

class nr_base_vseq extends uvm_sequence;
    `uvm_object_utils(nr_base_vseq)
    `uvm_declare_p_sequencer(nr_virtual_sequencer)

    function new(string name = "nr_base_vseq");
        super.new(name);
    endfunction

    task automatic axil_raw_wr(
        input bit [7:0]  addr,
        input bit [31:0] data,
        input bit [3:0]  strb = 4'hF,
        input bit        skew = 1'b0,
        output bit [1:0] resp
    );
        axi4l_seq_item tr = axi4l_seq_item::type_id::create("axil_wr");
        tr.is_write       = 1'b1;
        tr.addr           = addr;
        tr.data           = data;
        tr.wstrb          = strb;
        tr.skew_aw_w      = skew;
        tr.w_delay_cycles = skew ? 1 : 0;
        start_item(tr, -1, p_sequencer.axil_sqr);
        finish_item(tr);
        resp = tr.resp;
    endtask

    task automatic axil_raw_rd(
        input  bit [7:0]  addr,
        output bit [31:0] data,
        output bit [1:0]  resp
    );
        axi4l_seq_item tr = axi4l_seq_item::type_id::create("axil_rd");
        tr.is_write = 1'b0;
        tr.addr     = addr;
        start_item(tr, -1, p_sequencer.axil_sqr);
        finish_item(tr);
        data = tr.data;
        resp = tr.resp;
    endtask

    task automatic program_slot_csrs(nr_slot_txn tr);
        uvm_status_e st;
        logic [31:0] slot_v, scram_v, grid_v;

        slot_v = (32'(tr.tb_len_bytes) << 8) | (32'(tr.scram_en) << 7) |
                 (32'(tr.crc_bypass) << 6) | (32'(tr.crc_type) << 5) |
                 (32'(tr.cp_type) << 4) | (32'(tr.fft_size) << 2) | 32'(tr.mod_order);
        scram_v = (32'(tr.scram_reinit_sym) << 31) | (32'(tr.cw_idx) << 26) |
                  (32'(tr.n_id) << 16) | 32'(tr.rnti);
        grid_v  = (32'(tr.dmrs_sym_mask) << 24) | (32'(tr.num_syms) << 16) |
                  (32'(tr.num_rb) << 8) | 32'(tr.start_rb);

        p_sequencer.reg_model.CFG_SLOT.write (st, slot_v);
        p_sequencer.reg_model.CFG_SCRAM.write(st, scram_v);
        p_sequencer.reg_model.CFG_GRID.write (st, grid_v);
        p_sequencer.reg_model.IRQ_EN.write   (st, 32'h0000_000F);
        p_sequencer.reg_model.IRQ_STAT.write (st, 32'h0000_000F); // W1C clear
    endtask

    task automatic wait_slot_done(output bit [31:0] irq_val);
        bit [1:0] resp;
        int       wd = 0;
        while (!p_sequencer.misc_vif.irq_o && wd < 200000) begin
            @(p_sequencer.misc_vif.mon_cb);
            wd++;
        end
        if (wd >= 200000) begin
            `uvm_fatal("TIMEOUT", "Timed out waiting for slot irq_o")
        end
        axil_raw_rd(8'h18, irq_val, resp);
    endtask

    task automatic exec_slot(nr_slot_txn tr);
        bit [1:0]  resp;
        bit [31:0] irq_val;
        bit [31:0] ctrl_v;
        axis_seq_item pkt;

        p_sequencer.rx_cfg.stall_profile = tr.stall_profile;
        program_slot_csrs(tr);

        ctrl_v = (32'(tr.loopback_bypass) << 6) | (32'(tr.dbg_tap_sel) << 3) | 32'h0000_0005;
        axil_raw_wr(8'h00, ctrl_v, 4'hF, 1'b0, resp);

        pkt = axis_seq_item::type_id::create("tb_pkt");
        pkt.pack_bytes(tr.tb_bytes);
        pkt.idle_pct = tr.tx_idle_pct;
        start_item(pkt, -1, p_sequencer.tx_sqr);
        finish_item(pkt);

        wait_slot_done(irq_val);
        if (!irq_val[0]) begin
            `uvm_error("SEQ_IRQ", $sformatf("Expected SLOT_DONE IRQ_STAT[0]=1, got 0x%08x", irq_val))
        end
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp);
    endtask
endclass

// ----------------------------------------------------------------------------
// 1. RAL Virtual Sequence
// ----------------------------------------------------------------------------
class nr_ral_vseq extends nr_base_vseq;
    `uvm_object_utils(nr_ral_vseq)

    function new(string name = "nr_ral_vseq");
        super.new(name);
    endfunction

    task body();
        uvm_reg_hw_reset_seq hw_rst_seq;
        uvm_reg_bit_bash_seq bash_seq;
        uvm_reg_access_seq   acc_seq;
        bit [31:0]           rdata;
        bit [1:0]            resp;
        uvm_status_e         st;
        uvm_reg_data_t       mir_v;

        `uvm_info("RAL_SEQ", "Running uvm_reg_hw_reset_seq ...", UVM_LOW)
        hw_rst_seq = uvm_reg_hw_reset_seq::type_id::create("hw_rst_seq");
        hw_rst_seq.model = p_sequencer.reg_model;
        hw_rst_seq.start(null);

        `uvm_info("RAL_SEQ", "Running uvm_reg_bit_bash_seq on safe RW CSRs ...", UVM_LOW)
        bash_seq = uvm_reg_bit_bash_seq::type_id::create("bash_seq");
        bash_seq.model = p_sequencer.reg_model;
        bash_seq.start(null);

        `uvm_info("RAL_SEQ", "Running uvm_reg_access_seq (frontdoor + backdoor) ...", UVM_LOW)
        acc_seq = uvm_reg_access_seq::type_id::create("acc_seq");
        acc_seq.model = p_sequencer.reg_model;
        acc_seq.start(null);

        // Directed VERSION + RO check
        p_sequencer.reg_model.VERSION.read(st, mir_v);
        if (mir_v !== 32'h3547_0100) begin
            `uvm_error("RAL_VER", $sformatf("VERSION expected 0x35470100 got 0x%08x", mir_v))
        end

        // Partial WSTRB byte-enable test (write byte 1 only of CFG_GRID) + skewed AW/W
        axil_raw_wr(8'h0C, 32'h0104_0802, 4'hF, 1'b1, resp);
        axil_raw_wr(8'h0C, 32'hAAAA_BBAA, 4'b0010, 1'b0, resp);
        axil_raw_rd(8'h0C, rdata, resp);
        if (rdata !== 32'h0104_BB02) begin
            `uvm_error("RAL_WSTRB", $sformatf("Partial WSTRB failed: got 0x%08x exp 0x0104BB02", rdata))
        end

        // Unmapped address SLVERR (2'b10) check on write and read
        axil_raw_wr(8'h40, 32'h1234_5678, 4'hF, 1'b0, resp);
        if (resp !== 2'b10) begin
            `uvm_error("RAL_SLVERR", $sformatf("Expected SLVERR (2) on unmapped write, got %0d", resp))
        end
        axil_raw_rd(8'h44, rdata, resp);
        if (resp !== 2'b10) begin
            `uvm_error("RAL_SLVERR", $sformatf("Expected SLVERR (2) on unmapped read, got %0d", resp))
        end

        // Directed IRQ_EN masking & W1C check using invalid config error trigger
        axil_raw_wr(8'h14, 32'h0000_0000, 4'hF, 1'b0, resp); // IRQ_EN = 0
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp); // Clear
        axil_raw_wr(8'h04, 32'h0000_000C, 4'hF, 1'b0, resp); // Invalid fft=3, tb_len=0
        axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp); // EN=1, START_SLOT=1
        repeat (3) @(p_sequencer.misc_vif.mon_cb);
        if (p_sequencer.misc_vif.irq_o !== 1'b0) begin
            `uvm_error("RAL_IRQ", "irq_o asserted despite IRQ_EN==0")
        end
        axil_raw_wr(8'h14, 32'h0000_0002, 4'hF, 1'b0, resp); // Enable CFG_ERR IE
        repeat (2) @(p_sequencer.misc_vif.mon_cb);
        if (p_sequencer.misc_vif.irq_o !== 1'b1) begin
            `uvm_error("RAL_IRQ", "irq_o did not assert when CFG_ERR & IRQ_EN[1] set")
        end
        axil_raw_wr(8'h18, 32'h0000_0002, 4'hF, 1'b0, resp); // W1C clear bit 1
        axil_raw_wr(8'h1C, 32'h0000_000F, 4'hF, 1'b0, resp); // W1C clear ERR_STAT
        repeat (2) @(p_sequencer.misc_vif.mon_cb);
        if (p_sequencer.misc_vif.irq_o !== 1'b0) begin
            `uvm_error("RAL_W1C", "irq_o remained high after W1C clear")
        end
    endtask
endclass

// ----------------------------------------------------------------------------
// 2. Directed 3GPP & Stage-Tap Virtual Sequence
// ----------------------------------------------------------------------------
class nr_directed_phy_vseq extends nr_base_vseq;
    `uvm_object_utils(nr_directed_phy_vseq)

    function new(string name = "nr_directed_phy_vseq");
        super.new(name);
    endfunction

    task body();
        nr_slot_txn tr;
        bit [1:0]   resp;
        axis_seq_item lb_pkt;
        bit [31:0]  irq_val;

        // A. Debug Tap Isolation (TAP=1..4, Extended CP + 64-QAM + DM-RS + Sym Reinit)
        for (int tap = 1; tap <= 4; tap++) begin
            tr = nr_slot_txn::type_id::create($sformatf("dir_tap%0d", tap));
            tr.mod_order        = 2'd2;
            tr.fft_size         = 2'd1;
            tr.cp_type          = 1'b1;
            tr.crc_type         = 1'b0;
            tr.crc_bypass       = 1'b0;
            tr.scram_en         = 1'b1;
            tr.scram_reinit_sym = 1'b1;
            tr.tb_len_bytes     = 12'd45;
            tr.rnti             = 16'h4A21;
            tr.n_id             = 10'd319;
            tr.cw_idx           = 1'b1;
            tr.start_rb         = 8'd1;
            tr.num_rb           = 8'd5;
            tr.num_syms         = 8'd5;
            tr.dmrs_sym_mask    = 8'h0A;
            tr.dbg_tap_sel      = 3'(tap);
            tr.stall_profile    = 0;
            tr.tx_idle_pct      = 0;
            tr.gen_random_payload();
            exec_slot(tr);
        end

        // B. Full 24-mode (4 Mod x 3 FFT x 2 CP) Matrix covering CRC/Scram/RB/DMRS/Stall corners
        for (int f = 0; f < 3; f++) begin
            int max_r = (f == 0) ? 4 : ((f == 1) ? 8 : 16);
            for (int m = 0; m < 4; m++) begin
                for (int c = 0; c < 2; c++) begin
                    int idx = f * 8 + m * 2 + c;
                    int qm  = (m + 1) * 2;
                    int cap_bits;
                    tr = nr_slot_txn::type_id::create($sformatf("dir_m%0d", idx));
                    tr.mod_order        = 2'(m);
                    tr.fft_size         = 2'(f);
                    tr.cp_type          = bit'(c);
                    tr.crc_type         = bit'((idx % 3) == 1);
                    tr.crc_bypass       = bit'((idx % 3) == 2);
                    tr.scram_en         = bit'((idx % 2) == 1);
                    tr.scram_reinit_sym = bit'(c);
                    tr.rnti             = 16'h1000 + 16'(idx * 17);
                    tr.n_id             = 10'((idx * 41) % 1008);
                    tr.cw_idx           = bit'(idx & 1);
                    tr.dbg_tap_sel      = 3'd0;
                    tr.stall_profile    = (idx % 3); // Rotates 0=none, 1=light, 2=heavy across every Mod!
                    tr.tx_idle_pct      = (c == 0) ? 0 : 10;

                    if (c == 0) begin
                        tr.start_rb      = 8'd0;
                        tr.num_rb        = 8'(max_r); // max_rb bin
                        tr.num_syms      = 8'd4;
                        tr.dmrs_sym_mask = ((idx % 4) == 0) ? 8'h00 : 8'h04;
                    end else begin
                        if ((idx % 4) == 3) begin
                            tr.start_rb  = 8'(max_r - 1);
                            tr.num_rb    = 8'd1;      // min_1rb bin
                        end else begin
                            tr.start_rb  = 8'd1;
                            tr.num_rb    = 8'(max_r - 2); // partial_rb bin
                        end
                        tr.num_syms      = 8'd5;
                        tr.dmrs_sym_mask = 8'h0A;     // multi_dmrs bin
                    end
                    cap_bits = tr.calc_data_res() * qm;
                    tr.tb_len_bytes = 12'(((cap_bits / 8) - 4) / 2);
                    if (tr.tb_len_bytes < 12'd4) tr.tb_len_bytes = 12'd4;
                    tr.gen_random_payload();
                    exec_slot(tr);
                end
            end
        end

        // C. Explicit CRC_BYPASS x SCRAM_EN=0 cross corner & Loopback Bypass
        tr = nr_slot_txn::type_id::create("dir_bypass_noscram");
        tr.mod_order = 2'd3; tr.fft_size = 2'd0; tr.cp_type = 1'b0;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b1; tr.scram_en = 1'b0;
        tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd0; tr.num_rb = 8'd4;
        tr.num_syms = 8'd3; tr.dmrs_sym_mask = 8'h01; tr.tb_len_bytes = 12'd32;
        tr.dbg_tap_sel = 3'd0; tr.stall_profile = 2; tr.tx_idle_pct = 15;
        tr.gen_random_payload();
        exec_slot(tr);

        p_sequencer.rx_cfg.stall_profile = 1;
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp);
        axil_raw_wr(8'h00, 32'h0000_0045, 4'hF, 1'b0, resp); // LOOPBACK_BYPASS=1, EN=1, START=1
        lb_pkt = axis_seq_item::type_id::create("lb_pkt");
        for (int w = 0; w < 8; w++) begin
            lb_pkt.words.push_back(32'hFACE_0000 + w);
            lb_pkt.keeps.push_back(4'hF);
            lb_pkt.tusers.push_back(8'd0);
        end
        lb_pkt.idle_pct = 10;
        start_item(lb_pkt, -1, p_sequencer.tx_sqr);
        finish_item(lb_pkt);
        wait_slot_done(irq_val);
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp);
    endtask
endclass

// ----------------------------------------------------------------------------
// 3. Constrained-Random Stress + Mid-Slot SOFT_RST Virtual Sequence
// ----------------------------------------------------------------------------
class nr_rand_stress_vseq extends nr_base_vseq;
    `uvm_object_utils(nr_rand_stress_vseq)

    int unsigned num_slots = 24;

    function new(string name = "nr_rand_stress_vseq");
        super.new(name);
    endfunction

    task body();
        nr_slot_txn   tr;
        bit [1:0]     resp;
        bit [31:0]    rdata;
        axis_seq_item pkt;

        void'($value$plusargs("NUM_SLOTS=%d", num_slots));

        for (int s = 0; s < int'(num_slots); s++) begin
            tr = nr_slot_txn::type_id::create($sformatf("rand_slot_%0d", s));
            if (!tr.randomize() with {
                dbg_tap_sel == 3'd0;
                stall_profile == (s % 3);
            }) begin
                `uvm_fatal("RAND_FAIL", "Failed to randomize nr_slot_txn")
            end
            tr.gen_random_payload();
            exec_slot(tr);
        end

        // Mid-slot SOFT_RST interruption + clean recovery slot
        `uvm_info("RAND_SEQ", "Injecting mid-slot SOFT_RST on FFT256 slot...", UVM_LOW)
        tr = nr_slot_txn::type_id::create("soft_rst_victim");
        tr.mod_order = 2'd3; tr.fft_size = 2'd2; tr.cp_type = 1'b0;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b1; tr.start_rb = 8'd0; tr.num_rb = 8'd16;
        tr.num_syms = 8'd6; tr.dmrs_sym_mask = 8'h04; tr.tb_len_bytes = 12'd64;
        tr.stall_profile = 2; tr.tx_idle_pct = 0;
        tr.gen_random_payload();

        p_sequencer.rx_cfg.stall_profile = 2;
        program_slot_csrs(tr);
        axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp);
        pkt = axis_seq_item::type_id::create("victim_pkt");
        pkt.pack_bytes(tr.tb_bytes);
        start_item(pkt, -1, p_sequencer.tx_sqr);
        finish_item(pkt);

        // Wait until slot is deep inside IFFT before asserting SOFT_RST
        repeat (150) @(p_sequencer.misc_vif.mon_cb);
        axil_raw_wr(8'h00, 32'h0000_0003, 4'hF, 1'b0, resp); // SOFT_RST=1, EN=1
        p_sequencer.rx_mon_ref.flush();
        p_sequencer.sb_ref.flush_on_soft_rst();
        p_sequencer.pred_ref.notify_soft_rst();

        repeat (4) @(p_sequencer.misc_vif.mon_cb);
        axil_raw_rd(8'h10, rdata, resp);
        if (rdata[0]) begin
            `uvm_error("SOFT_RST", $sformatf("STATUS.BUSY still high after SOFT_RST: 0x%08x", rdata))
        end

        // Clean recovery slot
        tr = nr_slot_txn::type_id::create("soft_rst_recovery");
        tr.mod_order = 2'd3; tr.fft_size = 2'd2; tr.cp_type = 1'b1;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd2; tr.num_rb = 8'd10;
        tr.num_syms = 8'd3; tr.dmrs_sym_mask = 8'h02; tr.tb_len_bytes = 12'd48;
        tr.stall_profile = 1; tr.tx_idle_pct = 5;
        tr.gen_random_payload();
        exec_slot(tr);
    endtask
endclass

// ----------------------------------------------------------------------------
// 4. Error-Corner & UVM-Callback Injection Virtual Sequence
// ----------------------------------------------------------------------------
class nr_error_corner_vseq extends nr_base_vseq;
    `uvm_object_utils(nr_error_corner_vseq)

    function new(string name = "nr_error_corner_vseq");
        super.new(name);
    endfunction

    task automatic trigger_cfg_err(
        input string tag,
        input bit [31:0] slot_v,
        input bit [31:0] grid_v,
        input bit [3:0]  exp_err_mask
    );
        bit [31:0] err_r, irq_r;
        bit [1:0]  resp;

        axil_raw_wr(8'h14, 32'h0000_000F, 4'hF, 1'b0, resp);
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp);
        axil_raw_wr(8'h1C, 32'h0000_000F, 4'hF, 1'b0, resp);
        axil_raw_wr(8'h04, slot_v, 4'hF, 1'b0, resp);
        axil_raw_wr(8'h0C, grid_v, 4'hF, 1'b0, resp);
        axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp);

        repeat (3) @(p_sequencer.misc_vif.mon_cb);
        axil_raw_rd(8'h1C, err_r, resp);
        axil_raw_rd(8'h18, irq_r, resp);
        if ((err_r[3:0] & exp_err_mask) != exp_err_mask) begin
            `uvm_error("ERR_CORNER", $sformatf("%s: ERR_STAT=0x%1x missing mask 0x%1x", tag, err_r[3:0], exp_err_mask))
        end
        if (!irq_r[1]) begin
            `uvm_error("ERR_CORNER", $sformatf("%s: CFG_ERR IRQ bit not set (0x%08x)", tag, irq_r))
        end
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp);
        axil_raw_wr(8'h1C, 32'h0000_000F, 4'hF, 1'b0, resp);
    endtask

    task body();
        nr_slot_txn         tr;
        axis_err_inject_cb  err_cb;
        axis_seq_item       pkt;
        bit [1:0]           resp;
        bit [31:0]          irq_val;

        // 1. All 4 invalid config corner errors
        trigger_cfg_err("ERR_FFT",  32'h0000_108C, 32'h0002_0400, 4'b0001);
        trigger_cfg_err("ERR_RB",   32'h0000_1080, 32'h0002_0000, 4'b0010);
        trigger_cfg_err("ERR_SYMS", 32'h0000_1080, 32'h000F_0400, 4'b0100);
        trigger_cfg_err("ERR_LEN",  32'h000F_FF80, 32'h0001_0400, 4'b1000);

        // 2. START_SLOT issued while BUSY == 1 (running slot must complete untouched)
        tr = nr_slot_txn::type_id::create("busy_overlap_slot");
        tr.mod_order = 2'd0; tr.fft_size = 2'd1; tr.cp_type = 1'b0;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd0; tr.num_rb = 8'd8;
        tr.num_syms = 8'd4; tr.dmrs_sym_mask = 8'h00; tr.tb_len_bytes = 12'd24;
        tr.stall_profile = 0; tr.tx_idle_pct = 0;
        tr.gen_random_payload();

        p_sequencer.rx_cfg.stall_profile = 0;
        program_slot_csrs(tr);
        axil_raw_wr(8'h14, 32'h0000_0001, 4'hF, 1'b0, resp); // Wait specifically on SLOT_DONE_IE
        axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp);
        pkt = axis_seq_item::type_id::create("busy_pkt");
        pkt.pack_bytes(tr.tb_bytes);
        start_item(pkt, -1, p_sequencer.tx_sqr);
        finish_item(pkt);
        repeat (20) @(p_sequencer.misc_vif.mon_cb);
        axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp); // Must be safely ignored while BUSY
        wait_slot_done(irq_val);
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp);

        // 3. Callback-injected UNDERFLOW and OVERFLOW corners
        err_cb = axis_err_inject_cb::type_id::create("err_cb");
        uvm_callbacks #(axis_driver, axis_driver_cb)::add(p_sequencer.tx_drv_ref, err_cb);

        err_cb.mode = axis_err_inject_cb::ERR_UNDERFLOW;
        tr = nr_slot_txn::type_id::create("cb_underflow_slot");
        tr.mod_order = 2'd0; tr.fft_size = 2'd0; tr.cp_type = 1'b0;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd0; tr.num_rb = 8'd4;
        tr.num_syms = 8'd2; tr.dmrs_sym_mask = 8'h00; tr.tb_len_bytes = 12'd16;
        tr.stall_profile = 0; tr.tx_idle_pct = 0;
        tr.gen_random_payload();
        p_sequencer.rx_cfg.stall_profile = 0;
        program_slot_csrs(tr);
        axil_raw_wr(8'h14, 32'h0000_0001, 4'hF, 1'b0, resp); // Wait specifically on SLOT_DONE_IE
        axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp);
        pkt = axis_seq_item::type_id::create("uf_pkt");
        pkt.pack_bytes(tr.tb_bytes);
        start_item(pkt, -1, p_sequencer.tx_sqr);
        finish_item(pkt);
        wait_slot_done(irq_val);
        if (!irq_val[2]) begin
            `uvm_error("ERR_CB_UF", $sformatf("Expected UNDERFLOW IRQ_STAT[2]=1 got 0x%08x", irq_val))
        end
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp);

        err_cb.mode = axis_err_inject_cb::ERR_OVERFLOW;
        tr = nr_slot_txn::type_id::create("cb_overflow_slot");
        tr.mod_order = 2'd1; tr.fft_size = 2'd0; tr.cp_type = 1'b0;
        tr.crc_type  = 1'b1; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd0; tr.num_rb = 8'd4;
        tr.num_syms = 8'd2; tr.dmrs_sym_mask = 8'h00; tr.tb_len_bytes = 12'd12;
        tr.stall_profile = 1; tr.tx_idle_pct = 0;
        tr.gen_random_payload();
        p_sequencer.rx_cfg.stall_profile = 1;
        program_slot_csrs(tr);
        axil_raw_wr(8'h14, 32'h0000_0001, 4'hF, 1'b0, resp); // Wait specifically on SLOT_DONE_IE
        axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp);
        pkt = axis_seq_item::type_id::create("of_pkt");
        pkt.pack_bytes(tr.tb_bytes);
        start_item(pkt, -1, p_sequencer.tx_sqr);
        finish_item(pkt);
        wait_slot_done(irq_val);
        if (!irq_val[3]) begin
            `uvm_error("ERR_CB_OF", $sformatf("Expected OVERFLOW IRQ_STAT[3]=1 got 0x%08x", irq_val))
        end
        axil_raw_wr(8'h18, 32'h0000_000F, 4'hF, 1'b0, resp);

        uvm_callbacks #(axis_driver, axis_driver_cb)::delete(p_sequencer.tx_drv_ref, err_cb);

        // Clean final recovery verification slot
        tr = nr_slot_txn::type_id::create("post_err_recovery");
        tr.mod_order = 2'd2; tr.fft_size = 2'd0; tr.cp_type = 1'b1;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b1; tr.start_rb = 8'd0; tr.num_rb = 8'd4;
        tr.num_syms = 8'd3; tr.dmrs_sym_mask = 8'h02; tr.tb_len_bytes = 12'd24;
        tr.stall_profile = 1; tr.tx_idle_pct = 0;
        tr.gen_random_payload();
        exec_slot(tr);
    endtask
endclass

// ----------------------------------------------------------------------------
// 5. Phase 4 CDV Coverage Closure & Saturation Audit Virtual Sequence
// ----------------------------------------------------------------------------
class nr_cdv_closure_vseq extends nr_base_vseq;
    `uvm_object_utils(nr_cdv_closure_vseq)

    function new(string name = "nr_cdv_closure_vseq");
        super.new(name);
    endfunction

    task automatic axil_ext_wr(
        input bit [7:0]  addr,
        input bit [31:0] data,
        input bit [3:0]  strb,
        input bit        skew_aw,
        input bit        skew_w,
        input int        b_dly,
        output bit [1:0] resp
    );
        axi4l_seq_item tr = axi4l_seq_item::type_id::create("axil_ext_wr");
        tr.is_write         = 1'b1;
        tr.addr             = addr;
        tr.data             = data;
        tr.wstrb            = strb;
        tr.skew_aw_w        = skew_aw;
        tr.skew_w_before_aw = skew_w;
        tr.w_delay_cycles   = 2;
        tr.bready_delay     = b_dly;
        start_item(tr, -1, p_sequencer.axil_sqr);
        finish_item(tr);
        resp = tr.resp;
    endtask

    task automatic axil_ext_rd(
        input  bit [7:0]  addr,
        input  int        r_dly,
        output bit [31:0] data,
        output bit [1:0]  resp
    );
        axi4l_seq_item tr = axi4l_seq_item::type_id::create("axil_ext_rd");
        tr.is_write     = 1'b0;
        tr.addr         = addr;
        tr.rready_delay = r_dly;
        start_item(tr, -1, p_sequencer.axil_sqr);
        finish_item(tr);
        data = tr.data;
        resp = tr.resp;
    endtask

    task body();
        nr_slot_txn   tr;
        axis_seq_item pkt;
        bit [1:0]     resp;
        bit [31:0]    rdata;
        int           delays[8] = '{25, 245, 255, 600, 1340, 1420, 1780, 2100};

        // 1. AXI4-Lite protocol corners (W-before-AW, BREADY/RREADY backpressure, WSTRB corners)
        axil_ext_wr(8'h08, 32'h8001_1234, 4'hF, 1'b0, 1'b1, 2, resp);
        axil_ext_wr(8'h08, 32'h00AA_5500, 4'b1010, 1'b1, 1'b0, 2, resp);
        axil_ext_rd(8'h08, 2, rdata, resp);
        axil_ext_wr(8'h00, 32'h0000_0004, 4'hF, 1'b0, 1'b0, 1, resp);   // EN=0, START=1 (ignored)
        axil_ext_wr(8'h00, 32'h0000_0007, 4'b0010, 1'b0, 1'b0, 0, resp); // CTRL write wstrb[0]==0
        axil_ext_wr(8'h18, 32'h0000_000F, 4'b0010, 1'b0, 1'b0, 0, resp); // IRQ_STAT wstrb[0]==0
        axil_ext_wr(8'h1C, 32'h0000_000F, 4'b0010, 1'b0, 1'b0, 0, resp); // ERR_STAT wstrb[0]==0
        axil_ext_wr(8'h00, 32'h0000_0001, 4'hF, 1'b0, 1'b0, 0, resp);   // EN=1, START=0

        // 2. Full 14-symbol NR slot (sym_q >= 8 / nxt_sym >= 8 paths + large slot)
        tr = nr_slot_txn::type_id::create("cdv_14sym_fft128");
        tr.mod_order = 2'd2; tr.fft_size = 2'd1; tr.cp_type = 1'b0;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b1; tr.rnti = 16'hA55A; tr.n_id = 10'd777; tr.cw_idx = 1'b0;
        tr.start_rb = 8'd1; tr.num_rb = 8'd6; tr.num_syms = 8'd14;
        tr.dmrs_sym_mask = 8'h42; tr.tb_len_bytes = 12'd128;
        tr.dbg_tap_sel = 3'd0; tr.stall_profile = 1; tr.tx_idle_pct = 5;
        tr.gen_random_payload();
        exec_slot(tr);

        // 3. High-PAPR positive & negative IFFT saturation stress (catches BUG_IFFT_OVF_WRAP)
        for (int pol = 0; pol < 2; pol++) begin
            tr = nr_slot_txn::type_id::create($sformatf("cdv_sat_%s", pol == 0 ? "pos" : "neg"));
            tr.mod_order = 2'd0; tr.fft_size = 2'd2; tr.cp_type = 1'b0;
            tr.crc_type  = 1'b0; tr.crc_bypass = 1'b1; tr.scram_en = 1'b0;
            tr.scram_reinit_sym = 1'b0; tr.rnti = 16'h0001; tr.n_id = 10'd0; tr.cw_idx = 1'b0;
            tr.start_rb = 8'd0; tr.num_rb = 8'd16; tr.num_syms = 8'd2;
            tr.dmrs_sym_mask = 8'h00; tr.tb_len_bytes = 12'd96;
            tr.dbg_tap_sel = 3'd0; tr.stall_profile = 0; tr.tx_idle_pct = 0;
            tr.tb_bytes.delete();
            for (int b = 0; b < 96; b++) tr.tb_bytes.push_back((pol == 0) ? 8'h00 : 8'hFF);
            exec_slot(tr);
        end

        // 4. Heavy bursty-stall byte-tap & unaligned tail length (pack_cnt_q < 3 under backpressure)
        for (int tap = 1; tap <= 2; tap++) begin
            tr = nr_slot_txn::type_id::create($sformatf("cdv_stall_tap%0d", tap));
            tr.mod_order = 2'd1; tr.fft_size = 2'd0; tr.cp_type = 1'b0;
            tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
            tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd0; tr.num_rb = 8'd4;
            tr.num_syms = 8'd4; tr.dmrs_sym_mask = 8'h00; tr.tb_len_bytes = 12'd49;
            tr.dbg_tap_sel = 3'(tap); tr.stall_profile = 3; tr.tx_idle_pct = 0;
            tr.gen_random_payload();
            exec_slot(tr);
        end

        // 4b. Sustained bursty backpressure across full PHY pipeline (TAP_IQ_OUT)
        tr = nr_slot_txn::type_id::create("cdv_fullpipe_burst_stall");
        tr.mod_order = 2'd2; tr.fft_size = 2'd0; tr.cp_type = 1'b0;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd0; tr.num_rb = 8'd4;
        tr.num_syms = 8'd2; tr.dmrs_sym_mask = 8'h01; tr.tb_len_bytes = 12'd24;
        tr.dbg_tap_sel = 3'd0; tr.stall_profile = 3; tr.tx_idle_pct = 0;
        tr.gen_random_payload();
        exec_slot(tr);

        // 5. Staggered mid-slot SOFT_RST across ZERO_MEM / DMRS_SKIP / IFFT / BITREV / EMIT_CP + clean recovery
        foreach (delays[d]) begin
            tr = nr_slot_txn::type_id::create($sformatf("cdv_srst_%0d", d));
            tr.mod_order = 2'd2; tr.fft_size = 2'd2; tr.cp_type = 1'b1;
            tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
            tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd4; tr.num_rb = 8'd4;
            tr.num_syms = 8'd2; tr.dmrs_sym_mask = 8'h01; tr.tb_len_bytes = 12'd32;
            tr.stall_profile = 3; tr.tx_idle_pct = 0;
            tr.gen_random_payload();

            p_sequencer.rx_cfg.stall_profile = 3;
            program_slot_csrs(tr);
            axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp);
            pkt = axis_seq_item::type_id::create("srst_pkt");
            pkt.pack_bytes(tr.tb_bytes);
            start_item(pkt, -1, p_sequencer.tx_sqr);
            finish_item(pkt);
            repeat (delays[d]) @(p_sequencer.misc_vif.mon_cb);
            axil_raw_wr(8'h00, 32'h0000_0003, 4'hF, 1'b0, resp);
            p_sequencer.rx_mon_ref.flush();
            p_sequencer.sb_ref.flush_on_soft_rst();
            p_sequencer.pred_ref.notify_soft_rst();
            repeat (4) @(p_sequencer.misc_vif.mon_cb);
        end
        p_sequencer.rx_cfg.stall_profile = 0;

        // 6. Zero-kept empty TLAST underflow beat followed by SOFT_RST + clean recovery
        tr = nr_slot_txn::type_id::create("cdv_empty_tlast");
        tr.mod_order = 2'd0; tr.fft_size = 2'd0; tr.cp_type = 1'b0;
        tr.crc_type  = 1'b0; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b0; tr.start_rb = 8'd0; tr.num_rb = 8'd4;
        tr.num_syms = 8'd2; tr.dmrs_sym_mask = 8'h00; tr.tb_len_bytes = 12'd16;
        tr.stall_profile = 0; tr.tx_idle_pct = 0;
        tr.gen_random_payload();
        program_slot_csrs(tr);
        axil_raw_wr(8'h00, 32'h0000_0005, 4'hF, 1'b0, resp);
        pkt = axis_seq_item::type_id::create("empty_tlast_pkt");
        pkt.words.push_back(32'd0);
        pkt.keeps.push_back(4'b0000);
        pkt.tusers.push_back(8'd0);
        start_item(pkt, -1, p_sequencer.tx_sqr);
        finish_item(pkt);
        repeat (5) @(p_sequencer.misc_vif.mon_cb);
        axil_raw_rd(8'h18, rdata, resp);
        if (!rdata[2]) begin
            `uvm_error("CDV_EMPTY", $sformatf("Expected UNDERFLOW on zero-keep TLAST, got 0x%08x", rdata))
        end
        axil_raw_wr(8'h00, 32'h0000_0003, 4'hF, 1'b0, resp);
        p_sequencer.rx_mon_ref.flush();
        p_sequencer.sb_ref.flush_on_soft_rst();
        p_sequencer.pred_ref.notify_soft_rst();
        repeat (4) @(p_sequencer.misc_vif.mon_cb);

        // Final clean slot confirming recovery
        tr = nr_slot_txn::type_id::create("cdv_final_clean");
        tr.mod_order = 2'd3; tr.fft_size = 2'd1; tr.cp_type = 1'b1;
        tr.crc_type  = 1'b1; tr.crc_bypass = 1'b0; tr.scram_en = 1'b1;
        tr.scram_reinit_sym = 1'b1; tr.start_rb = 8'd0; tr.num_rb = 8'd8;
        tr.num_syms = 8'd4; tr.dmrs_sym_mask = 8'h05; tr.tb_len_bytes = 12'd40;
        tr.stall_profile = 1; tr.tx_idle_pct = 0;
        tr.gen_random_payload();
        exec_slot(tr);
    endtask
endclass
