// ============================================================================
// File: tb/verilator/tb_nr_pdsch_dpi.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Verilator 5.054 self-checking co-simulation testbench against
//              C++17 3GPP reference model (cmodel) via DPI-C across CSR tests,
//              DBG_TAP_SEL 0..4 isolation, 24-mode matrix + backpressure,
//              LOOPBACK_BYPASS, UNDERFLOW/OVERFLOW, and mid-slot SOFT_RST.
// ============================================================================
module tb_nr_pdsch_dpi;
    import nr_phy_pkg::*;

    // ------------------------------------------------------------------------
    // DPI-C Imports matching cmodel/include/nr_dpi.h
    // ------------------------------------------------------------------------
    import "DPI-C" function void nr_dpi_reset();
    import "DPI-C" function int unsigned nr_dpi_validate_cfg(
        input int mod_order,
        input int fft_size,
        input int cp_type,
        input int crc_type,
        input int crc_bypass,
        input int scram_en,
        input int scram_reinit_sym,
        input int tb_len_bytes,
        input int rnti,
        input int n_id,
        input int cw_idx,
        input int start_rb,
        input int num_rb,
        input int num_syms,
        input int dmrs_sym_mask
    );
    import "DPI-C" function void nr_dpi_push_tb_byte(input int byte_val);
    import "DPI-C" function int nr_dpi_run_slot(
        input int mod_order,
        input int fft_size,
        input int cp_type,
        input int crc_type,
        input int crc_bypass,
        input int scram_en,
        input int scram_reinit_sym,
        input int tb_len_bytes,
        input int rnti,
        input int n_id,
        input int cw_idx,
        input int start_rb,
        input int num_rb,
        input int num_syms,
        input int dmrs_sym_mask
    );
    import "DPI-C" function int nr_dpi_get_stage_len(input int stage_id);
    import "DPI-C" function int unsigned nr_dpi_get_stage_word(input int stage_id, input int idx);
    import "DPI-C" function int unsigned nr_dpi_get_iq_tuser(input int idx);
    import "DPI-C" function void nr_dpi_clear_rtl_iq();
    import "DPI-C" function void nr_dpi_push_rtl_iq(input int unsigned packed_iq);
    import "DPI-C" function int unsigned nr_dpi_get_clip_count();
    import "DPI-C" function real nr_dpi_get_last_evm_pct();
    import "DPI-C" function real nr_dpi_eval_rtl_evm_pct();

    // ------------------------------------------------------------------------
    // Clock, Reset & DUT Signals
    // ------------------------------------------------------------------------
    logic        clk;
    logic        rst_n;

    logic [7:0]  s_axil_awaddr;
    logic        s_axil_awvalid;
    logic        s_axil_awready;
    logic [31:0] s_axil_wdata;
    logic [3:0]  s_axil_wstrb;
    logic        s_axil_wvalid;
    logic        s_axil_wready;
    logic [1:0]  s_axil_bresp;
    logic        s_axil_bvalid;
    logic        s_axil_bready;
    logic [7:0]  s_axil_araddr;
    logic        s_axil_arvalid;
    logic        s_axil_arready;
    logic [31:0] s_axil_rdata;
    logic [1:0]  s_axil_rresp;
    logic        s_axil_rvalid;
    logic        s_axil_rready;

    logic [31:0] s_axis_tb_tdata;
    logic [3:0]  s_axis_tb_tkeep;
    logic        s_axis_tb_tvalid;
    logic        s_axis_tb_tready;
    logic        s_axis_tb_tlast;

    logic [31:0] m_axis_iq_tdata;
    logic [7:0]  m_axis_iq_tuser;
    logic        m_axis_iq_tvalid;
    logic        m_axis_iq_tready;
    logic        m_axis_iq_tlast;
    logic        irq_o;

    initial clk = 1'b0;
    always #5 clk = ~clk;

    nr_pdsch_tx_top dut (.*);

    int unsigned fail_cnt = 0;

    // ------------------------------------------------------------------------
    // Helper Tasks: Reset & AXI4-Lite BFM
    // ------------------------------------------------------------------------
    task automatic apply_reset();
        rst_n            = 1'b0;
        s_axil_awaddr    = 8'd0;
        s_axil_awvalid   = 1'b0;
        s_axil_wdata     = 32'd0;
        s_axil_wstrb     = 4'hF;
        s_axil_wvalid    = 1'b0;
        s_axil_bready    = 1'b0;
        s_axil_araddr    = 8'd0;
        s_axil_arvalid   = 1'b0;
        s_axil_rready    = 1'b0;
        s_axis_tb_tdata  = 32'd0;
        s_axis_tb_tkeep  = 4'hF;
        s_axis_tb_tvalid = 1'b0;
        s_axis_tb_tlast  = 1'b0;
        m_axis_iq_tready = 1'b1;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);
    endtask

    task automatic axil_write(input logic [7:0] addr, input logic [31:0] data, input logic skew_w = 1'b0);
        @(posedge clk);
        s_axil_awaddr  <= addr;
        s_axil_awvalid <= 1'b1;
        s_axil_wdata   <= data;
        s_axil_wstrb   <= 4'hF;
        s_axil_wvalid  <= !skew_w;
        s_axil_bready  <= 1'b1;

        if (skew_w) begin
            @(posedge clk);
            while (!s_axil_awready) @(posedge clk);
            s_axil_awvalid <= 1'b0;
            s_axil_wvalid  <= 1'b1;
            @(posedge clk);
            while (!s_axil_wready) @(posedge clk);
            s_axil_wvalid <= 1'b0;
        end else begin
            logic aw_done, w_done;
            aw_done = 1'b0;
            w_done  = 1'b0;
            while (!(aw_done && w_done)) begin
                @(posedge clk);
                if (s_axil_awvalid && s_axil_awready) begin
                    aw_done = 1'b1;
                    s_axil_awvalid <= 1'b0;
                end
                if (s_axil_wvalid && s_axil_wready) begin
                    w_done = 1'b1;
                    s_axil_wvalid <= 1'b0;
                end
            end
        end

        while (!s_axil_bvalid) @(posedge clk);
        if (s_axil_bresp != 2'b00) begin
            $display("[FAIL] AXIL write addr=0x%02x bad bresp=%0d", addr, s_axil_bresp);
            fail_cnt++;
        end
        @(posedge clk);
        s_axil_bready <= 1'b0;
    endtask

    task automatic axil_read(input logic [7:0] addr, output logic [31:0] data);
        @(posedge clk);
        s_axil_araddr  <= addr;
        s_axil_arvalid <= 1'b1;
        s_axil_rready  <= 1'b1;
        @(posedge clk);
        while (!(s_axil_arvalid && s_axil_arready)) @(posedge clk);
        s_axil_arvalid <= 1'b0;
        while (!s_axil_rvalid) @(posedge clk);
        data = s_axil_rdata;
        if (s_axil_rresp != 2'b00) begin
            $display("[FAIL] AXIL read addr=0x%02x bad rresp=%0d", addr, s_axil_rresp);
            fail_cnt++;
        end
        @(posedge clk);
        s_axil_rready <= 1'b0;
    endtask

    // ------------------------------------------------------------------------
    // Slot Driver + C-Model Bit-Exact Checker
    // ------------------------------------------------------------------------
    task automatic run_and_check_slot(
        input string name,
        input int mod_order,
        input int fft_size,
        input int cp_type,
        input int crc_type,
        input int crc_bypass,
        input int scram_en,
        input int scram_reinit_sym,
        input int tb_len_bytes,
        input int rnti,
        input int n_id,
        input int cw_idx,
        input int start_rb,
        input int num_rb,
        input int num_syms,
        input int dmrs_sym_mask,
        input int dbg_tap_sel,
        input bit stall_backpressure,
        input int unsigned seed
    );
        int unsigned rng;
        byte unsigned tb_bytes[];
        int          rc;
        int          exp_len;
        int          out_idx;
        int          in_word_idx;
        int          total_words;
        int          mismatches;
        int          watchdog;
        logic [31:0] rval;
        real         evm_pct;

        rng = seed;
        tb_bytes = new[tb_len_bytes];
        nr_dpi_reset();
        for (int i = 0; i < tb_len_bytes; i++) begin
            rng = rng * 32'd1664525 + 32'd1013904223;
            tb_bytes[i] = byte'(rng[23:16]);
            nr_dpi_push_tb_byte(int'(tb_bytes[i]));
        end

        rc = nr_dpi_run_slot(
            mod_order, fft_size, cp_type, crc_type, crc_bypass,
            scram_en, scram_reinit_sym, tb_len_bytes, rnti, n_id,
            cw_idx, start_rb, num_rb, num_syms, dmrs_sym_mask
        );
        if (rc != 0) begin
            $display("[FAIL] %s: nr_dpi_run_slot returned error rc=%0d", name, rc);
            fail_cnt++;
            return;
        end

        // Program CSRs
        axil_write(8'h04, (32'(tb_len_bytes) << 8) | (32'(scram_en) << 7) | (32'(crc_bypass) << 6) |
                          (32'(crc_type) << 5) | (32'(cp_type) << 4) | (32'(fft_size) << 2) | 32'(mod_order));
        axil_write(8'h08, (32'(scram_reinit_sym) << 31) | (32'(cw_idx) << 26) |
                          (32'(n_id) << 16) | 32'(rnti));
        axil_write(8'h0C, (32'(dmrs_sym_mask) << 24) | (32'(num_syms) << 16) |
                          (32'(num_rb) << 8) | 32'(start_rb));
        axil_write(8'h14, 32'h0000_000F); // Enable all IRQs
        axil_write(8'h18, 32'h0000_000F); // Clear prior IRQs
        axil_write(8'h00, (32'(dbg_tap_sel) << 3) | 32'h0000_0005); // EN=1, START_SLOT=1

        exp_len     = nr_dpi_get_stage_len(dbg_tap_sel);
        total_words = (tb_len_bytes + 3) / 4;
        in_word_idx = 0;
        out_idx     = 0;
        mismatches  = 0;
        watchdog    = 0;
        if (dbg_tap_sel == 0) nr_dpi_clear_rtl_iq();

        while (watchdog < 200000) begin
            @(negedge clk);
            // Drive TB AXIS master
            if (in_word_idx < total_words) begin
                logic [31:0] wdata;
                logic [3:0]  wkeep;
                wdata = 32'd0;
                wkeep = 4'd0;
                for (int k = 0; k < 4; k++) begin
                    int bi;
                    bi = in_word_idx * 4 + k;
                    if (bi < tb_len_bytes) begin
                        wdata[k*8 +: 8] = tb_bytes[bi];
                        wkeep[k] = 1'b1;
                    end
                end
                s_axis_tb_tvalid = 1'b1;
                s_axis_tb_tdata  = wdata;
                s_axis_tb_tkeep  = wkeep;
                s_axis_tb_tlast  = (in_word_idx + 1 == total_words);
            end else begin
                s_axis_tb_tvalid = 1'b0;
                s_axis_tb_tlast  = 1'b0;
            end

            // Backpressure modulation
            if (stall_backpressure) begin
                rng = rng * 32'd1664525 + 32'd1013904223;
                m_axis_iq_tready = (rng[31:30] != 2'b00); // ~75% ready
            end else begin
                m_axis_iq_tready = 1'b1;
            end

            @(posedge clk);
            if (s_axis_tb_tvalid && s_axis_tb_tready) begin
                in_word_idx++;
            end

            if (m_axis_iq_tvalid && m_axis_iq_tready) begin
                if (out_idx < exp_len) begin
                    logic [31:0] exp_w;
                    exp_w = nr_dpi_get_stage_word(dbg_tap_sel, out_idx);
                    if (m_axis_iq_tdata !== exp_w) begin
                        if (mismatches < 8) begin
                            $display("[FAIL] %s tap=%0d idx=%0d got=0x%08x exp=0x%08x",
                                     name, dbg_tap_sel, out_idx, m_axis_iq_tdata, exp_w);
                        end
                        mismatches++;
                    end
                    if (dbg_tap_sel == 0) begin
                        logic [7:0] exp_tuser;
                        exp_tuser = 8'(nr_dpi_get_iq_tuser(out_idx));
                        if (m_axis_iq_tuser !== exp_tuser) begin
                            if (mismatches < 8) begin
                                $display("[FAIL] %s tuser idx=%0d got=0x%02x exp=0x%02x",
                                         name, out_idx, m_axis_iq_tuser, exp_tuser);
                            end
                            mismatches++;
                        end
                        nr_dpi_push_rtl_iq(m_axis_iq_tdata);
                    end
                end else begin
                    $display("[FAIL] %s tap=%0d extra beat beyond exp_len=%0d", name, dbg_tap_sel, exp_len);
                    mismatches++;
                end

                out_idx++;
                if (m_axis_iq_tlast) begin
                    break;
                end
            end
            watchdog++;
        end

        s_axis_tb_tvalid = 1'b0;
        s_axis_tb_tlast  = 1'b0;
        m_axis_iq_tready = 1'b1;

        if (watchdog >= 200000) begin
            $display("[FAIL] %s: Watchdog timeout (out_idx=%0d/%0d)", name, out_idx, exp_len);
            fail_cnt++;
            return;
        end
        if (out_idx != exp_len) begin
            $display("[FAIL] %s tap=%0d length mismatch got=%0d exp=%0d", name, dbg_tap_sel, out_idx, exp_len);
            fail_cnt++;
        end
        if (mismatches > 0) begin
            $display("[FAIL] %s tap=%0d total mismatches=%0d", name, dbg_tap_sel, mismatches);
            fail_cnt++;
        end

        // Check CSR status & IRQ
        @(posedge clk);
        axil_read(8'h10, rval);
        if (rval[1:0] != 2'b10) begin
            $display("[FAIL] %s STATUS expected DONE=1,BUSY=0 got 0x%08x", name, rval);
            fail_cnt++;
        end
        axil_read(8'h18, rval);
        if (!rval[0]) begin
            $display("[FAIL] %s IRQ_STAT[SLOT_DONE] not set: 0x%08x", name, rval);
            fail_cnt++;
        end
        if (!irq_o) begin
            $display("[FAIL] %s irq_o expected high", name);
            fail_cnt++;
        end
        axil_write(8'h18, 32'h0000_000F); // W1C

        if (dbg_tap_sel == 0) begin
            real ref_evm;
            real evm_diff;
            int unsigned clips;
            evm_pct  = nr_dpi_eval_rtl_evm_pct();
            ref_evm  = nr_dpi_get_last_evm_pct();
            clips    = nr_dpi_get_clip_count();
            evm_diff = (evm_pct > ref_evm) ? (evm_pct - ref_evm) : (ref_evm - evm_pct);
            if ((evm_diff > 1e-4) || ((clips == 0) && (evm_pct >= 0.05))) begin
                $display("[FAIL] %s RTL EVM mismatch/high: rtl=%0.4f%% ref=%0.4f%% clips=%0d",
                         name, evm_pct, ref_evm, clips);
                fail_cnt++;
            end else begin
                $display("[PASS] %-26s len=%4d evm=%0.4f%% clips=%0d (bit-exact)",
                         name, out_idx, evm_pct, clips);
            end
        end else begin
            $display("[PASS] %-26s tap=%0d words=%4d (bit-exact)", name, dbg_tap_sel, out_idx);
        end
    endtask

    // ------------------------------------------------------------------------
    // Main Regression Sequence
    // ------------------------------------------------------------------------
    logic [31:0] rdata;
    int          mode_idx;
    real         worst_evm;

    initial begin
        apply_reset();

        // Suite A: CSR Reset Defaults, Skewed AXI4L Write, Error Flags, W1C
        $display("=== Suite A: CSR Defaults, Config Validation & W1C ===");
        axil_read(8'h28, rdata);
        if (rdata !== 32'h3547_0100) begin
            $display("[FAIL] VERSION expected 0x35470100 got 0x%08x", rdata);
            fail_cnt++;
        end
        axil_read(8'h04, rdata);
        if (rdata !== 32'h0001_0080) fail_cnt++;
        axil_read(8'h08, rdata);
        if (rdata !== 32'h0000_0001) fail_cnt++;
        axil_read(8'h0C, rdata);
        if (rdata !== 32'h0001_0400) fail_cnt++;

        // Skewed AW/W write + invalid config test (FFT=3, num_rb=0, num_syms=15, tb_len=0)
        axil_write(8'h04, 32'h0000_000C, 1'b1); // fft=3, tb_len=0
        axil_write(8'h0C, 32'h000F_0000, 1'b0); // num_syms=15, num_rb=0
        axil_write(8'h14, 32'h0000_000F, 1'b0);
        axil_write(8'h00, 32'h0000_0005, 1'b0); // EN=1, START_SLOT=1
        @(posedge clk);
        axil_read(8'h1C, rdata);
        if (rdata[3:0] !== 4'b1111) begin
            $display("[FAIL] ERR_STAT expected 0xF got 0x%08x", rdata);
            fail_cnt++;
        end
        axil_read(8'h18, rdata);
        if (!rdata[1] || !irq_o) begin
            $display("[FAIL] CFG_ERR IRQ not asserted: 0x%08x irq=%b", rdata, irq_o);
            fail_cnt++;
        end
        axil_write(8'h18, 32'h0000_000F);
        axil_write(8'h1C, 32'h0000_000F);
        @(posedge clk);
        axil_read(8'h18, rdata);
        if ((rdata[3:0] !== 4'b0000) || irq_o) begin
            $display("[FAIL] W1C clear failed: irq_stat=0x%08x irq=%b", rdata, irq_o);
            fail_cnt++;
        end
        $display("[PASS] CSR defaults, skewed AXIL, CFG_ERR validation, and W1C");

        // Suite B: Debug Tap Isolation (TAP=1,2,3,4,0) on Extended CP + 64QAM + DM-RS + Sym-Reinit (CRC24A=0)
        $display("=== Suite B: Stage-by-Stage Debug Tap Isolation (0..4) ===");
        for (int tap = 1; tap <= 4; tap++) begin
            run_and_check_slot(
                $sformatf("tap%0d_64qam_fft128", tap),
                2, 1, 1, 0, 0, 1, 1,
                47, 32'h4A21, 319, 1, 1, 5, 5, 32'h0A,
                tap, 1'b0, 32'hCAFE_1000 + 32'(tap)
            );
        end
        run_and_check_slot(
            "tap0_64qam_fft128",
            2, 1, 1, 0, 0, 1, 1,
            47, 32'h4A21, 319, 1, 1, 5, 5, 32'h0A,
            0, 1'b1, 32'hCAFE_1000
        );

        // Suite C: 24-Mode Matrix (3 FFTs x 4 Mods x 2 CP/CRC/DM-RS variants) + Stall Backpressure
        $display("=== Suite C: 24-Mode Bit-Exact Matrix + AXI-Stream Backpressure ===");
        mode_idx = 0;
        worst_evm = 0.0;
        for (int f = 0; f < 3; f++) begin
            int nrb_max;
            nrb_max = (f == 0) ? 4 : ((f == 1) ? 8 : 16);
            for (int m = 0; m < 4; m++) begin
                int qm;
                qm = (m + 1) * 2;
                for (int c = 0; c < 2; c++) begin
                    int start_rb, num_rb, num_syms, mask, crc_t, crc_bp, sc_en, sc_re, tb_len;
                    int avail_bits;
                    real ev;
                    start_rb = (c == 0) ? 0 : ((nrb_max > 4) ? 2 : 1);
                    num_rb   = (c == 0) ? nrb_max : (nrb_max - start_rb - 1);
                    num_syms = (c == 0) ? 4 : 6;
                    mask     = (c == 0) ? 32'h04 : 32'h12;
                    crc_t    = (c == 0) ? 1 : 0;
                    crc_bp   = 0;
                    sc_en    = 1;
                    sc_re    = c;

                    avail_bits = 0;
                    for (int s = 0; s < num_syms; s++) begin
                        avail_bits += num_rb * (((s < 8) && ((mask >> s) & 1) != 0) ? 6 : 12) * qm;
                    end
                    tb_len = ((avail_bits / 8) - 4) / 2;
                    if (tb_len < 4) tb_len = 4;

                    run_and_check_slot(
                        $sformatf("m%02d_fft%0d_qam%0d_cp%0d", mode_idx, f, m, c),
                        m, f, c, crc_t, crc_bp, sc_en, sc_re,
                        tb_len, 32'h1001 + mode_idx, 17 + (mode_idx * 13), mode_idx & 1,
                        start_rb, num_rb, num_syms, mask,
                        0, 1'b1, 32'h5A5A_0001 + 32'(mode_idx)
                    );
                    ev = nr_dpi_eval_rtl_evm_pct();
                    if (ev > worst_evm) worst_evm = ev;
                    mode_idx++;
                end
            end
        end

        // Suite D: Loopback Bypass, Underflow, Overflow, Mid-Slot Soft Reset
        $display("=== Suite D: Loopback Bypass, Underflow, Overflow & Soft Reset ===");
        // D.1 Loopback Bypass
        axil_write(8'h18, 32'h0000_000F);
        axil_write(8'h00, 32'h0000_0045); // EN=1, START_SLOT=1, LOOPBACK_BYPASS=1
        begin
            logic [31:0] lb_rx[$];
            int          wd;
            for (int w = 0; w < 6; w++) begin
                @(negedge clk);
                s_axis_tb_tvalid = 1'b1;
                s_axis_tb_tdata  = 32'hA500_0000 + 32'(w * 32'h1111);
                s_axis_tb_tkeep  = 4'hF;
                s_axis_tb_tlast  = (w == 5);
                wd = 0;
                while (wd < 1000) begin
                    @(posedge clk);
                    if (m_axis_iq_tvalid && m_axis_iq_tready) lb_rx.push_back(m_axis_iq_tdata);
                    if (s_axis_tb_tready) break;
                    wd++;
                end
            end
            @(negedge clk);
            s_axis_tb_tvalid = 1'b0;
            s_axis_tb_tlast  = 1'b0;
            wd = 0;
            while (lb_rx.size() < 6 && wd < 1000) begin
                @(posedge clk);
                if (m_axis_iq_tvalid && m_axis_iq_tready) lb_rx.push_back(m_axis_iq_tdata);
                wd++;
            end
            if (lb_rx.size() != 6) begin
                $display("[FAIL] Loopback received %0d beats (expected 6)", lb_rx.size());
                fail_cnt++;
            end else begin
                for (int w = 0; w < 6; w++) begin
                    if (lb_rx[w] !== (32'hA500_0000 + 32'(w * 32'h1111))) begin
                        $display("[FAIL] Loopback beat %0d got 0x%08x", w, lb_rx[w]);
                        fail_cnt++;
                    end
                end
                $display("[PASS] Loopback bypass 6/6 beats matched");
            end
        end

        // D.2 Underflow test (tb_len=16, send 4 bytes + TLAST)
        axil_write(8'h04, (32'd16 << 8) | 32'h0000_0080); // QPSK FFT64 CRC24A(0) SCRAM(1)
        axil_write(8'h0C, 32'h0002_0400);
        axil_write(8'h14, 32'h0000_000F);
        axil_write(8'h18, 32'h0000_000F);
        axil_write(8'h00, 32'h0000_0005);
        begin
            int wd;
            @(negedge clk);
            s_axis_tb_tvalid = 1'b1;
            s_axis_tb_tdata  = 32'hDEADBEEF;
            s_axis_tb_tkeep  = 4'hF;
            s_axis_tb_tlast  = 1'b1;
            wd = 0;
            while (wd < 2000) begin
                @(posedge clk);
                if (s_axis_tb_tready) break;
                wd++;
            end
            @(negedge clk);
            s_axis_tb_tvalid = 1'b0;
            s_axis_tb_tlast  = 1'b0;
            wd = 0;
            while (wd < 50000) begin
                @(posedge clk);
                if (m_axis_iq_tvalid && m_axis_iq_tready && m_axis_iq_tlast) break;
                wd++;
            end
            if (wd >= 50000) begin
                $display("[FAIL] Underflow test watchdog timeout");
                fail_cnt++;
            end else begin
                @(posedge clk);
                axil_read(8'h18, rdata);
                if (!rdata[2]) begin
                    $display("[FAIL] Underflow test expected IRQ_STAT[2]=1 got 0x%08x", rdata);
                    fail_cnt++;
                end else begin
                    $display("[PASS] Underflow flag detected and pipeline drained cleanly");
                end
            end
        end

        // D.3 Overflow test (tb_len=8, send 12 bytes)
        axil_write(8'h04, (32'd8 << 8) | 32'h0000_0080);
        axil_write(8'h18, 32'h0000_000F);
        axil_write(8'h00, 32'h0000_0005);
        begin
            int wd;
            for (int w = 0; w < 3; w++) begin
                @(negedge clk);
                s_axis_tb_tvalid = 1'b1;
                s_axis_tb_tdata  = 32'h12345678 + 32'(w);
                s_axis_tb_tkeep  = 4'hF;
                s_axis_tb_tlast  = (w == 2);
                wd = 0;
                while (wd < 2000) begin
                    @(posedge clk);
                    if (s_axis_tb_tready) break;
                    wd++;
                end
            end
            @(negedge clk);
            s_axis_tb_tvalid = 1'b0;
            s_axis_tb_tlast  = 1'b0;
            wd = 0;
            while (wd < 50000) begin
                @(posedge clk);
                if (m_axis_iq_tvalid && m_axis_iq_tready && m_axis_iq_tlast) break;
                wd++;
            end
            if (wd >= 50000) begin
                $display("[FAIL] Overflow test watchdog timeout");
                fail_cnt++;
            end else begin
                @(posedge clk);
                axil_read(8'h18, rdata);
                if (!rdata[3]) begin
                    $display("[FAIL] Overflow test expected IRQ_STAT[3]=1 got 0x%08x", rdata);
                    fail_cnt++;
                end else begin
                    $display("[PASS] Overflow flag detected cleanly");
                end
            end
        end

        // D.4 Mid-slot SOFT_RST + clean recovery slot
        axil_write(8'h04, (32'd16 << 8) | 32'h0000_0080);
        axil_write(8'h00, 32'h0000_0005);
        @(negedge clk);
        s_axis_tb_tvalid = 1'b1;
        s_axis_tb_tdata  = 32'hCAFEBABE;
        s_axis_tb_tkeep  = 4'hF;
        s_axis_tb_tlast  = 1'b0;
        @(posedge clk);
        while (!s_axis_tb_tready) @(posedge clk);
        @(negedge clk);
        s_axis_tb_tvalid = 1'b0;
        axil_write(8'h00, 32'h0000_0003); // SOFT_RST=1, EN=1
        @(posedge clk);
        axil_read(8'h10, rdata);
        if (rdata[0]) begin
            $display("[FAIL] SOFT_RST failed to clear BUSY: 0x%08x", rdata);
            fail_cnt++;
        end
        run_and_check_slot(
            "post_soft_rst_recovery",
            3, 0, 0, 0, 1, 0, 0,
            16, 32'h00FF, 7, 0, 0, 4, 2, 1,
            0, 1'b0, 32'hBEEF_9999
        );

        axil_read(8'h20, rdata);
        $display("============================================================");
        $display("  Verilator DPI-C Co-Sim Summary: PKT_CNT=%0d worst_EVM=%0.4f%% fail_cnt=%0d",
                 rdata, worst_evm, fail_cnt);
        $display("============================================================");

        if (fail_cnt != 0) begin
            $fatal(1, "Phase 2 Verilator Co-Sim FAILED with %0d failures", fail_cnt);
        end
        $finish;
    end

endmodule
