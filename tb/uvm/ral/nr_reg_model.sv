// ============================================================================
// File: tb/uvm/ral/nr_reg_model.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM RAL register model for nr_pdsch_tx_top CSR space
//              (0x00..0x28) with exact reset values, W1C/RO policies, and
//              HDL backdoor paths into nr_axi4l_csr.
// ============================================================================

class nr_reg_ctrl extends uvm_reg;
    `uvm_object_utils(nr_reg_ctrl)
    rand uvm_reg_field en;
    uvm_reg_field      soft_rst;
    uvm_reg_field      start_slot;
    rand uvm_reg_field dbg_tap_sel;
    rand uvm_reg_field loopback_bypass;

    function new(string name = "nr_reg_ctrl");
        super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
        en              = uvm_reg_field::type_id::create("en");
        soft_rst        = uvm_reg_field::type_id::create("soft_rst");
        start_slot      = uvm_reg_field::type_id::create("start_slot");
        dbg_tap_sel     = uvm_reg_field::type_id::create("dbg_tap_sel");
        loopback_bypass = uvm_reg_field::type_id::create("loopback_bypass");

        en.configure              (this, 1, 0, "RW", 0, 1'b0, 1, 1, 0);
        soft_rst.configure        (this, 1, 1, "WO", 1, 1'b0, 1, 0, 0);
        start_slot.configure      (this, 1, 2, "WO", 1, 1'b0, 1, 0, 0);
        dbg_tap_sel.configure     (this, 3, 3, "RW", 0, 3'd0, 1, 1, 0);
        loopback_bypass.configure (this, 1, 6, "RW", 0, 1'b0, 1, 1, 0);
    endfunction
endclass

class nr_reg_cfg_slot extends uvm_reg;
    `uvm_object_utils(nr_reg_cfg_slot)
    rand uvm_reg_field mod_order;
    rand uvm_reg_field fft_size;
    rand uvm_reg_field cp_type;
    rand uvm_reg_field crc_type;
    rand uvm_reg_field crc_bypass;
    rand uvm_reg_field scram_en;
    rand uvm_reg_field tb_len_bytes;

    function new(string name = "nr_reg_cfg_slot");
        super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
        mod_order    = uvm_reg_field::type_id::create("mod_order");
        fft_size     = uvm_reg_field::type_id::create("fft_size");
        cp_type      = uvm_reg_field::type_id::create("cp_type");
        crc_type     = uvm_reg_field::type_id::create("crc_type");
        crc_bypass   = uvm_reg_field::type_id::create("crc_bypass");
        scram_en     = uvm_reg_field::type_id::create("scram_en");
        tb_len_bytes = uvm_reg_field::type_id::create("tb_len_bytes");

        mod_order.configure    (this,  2, 0, "RW", 0, 2'd0,    1, 1, 1);
        fft_size.configure     (this,  2, 2, "RW", 0, 2'd0,    1, 1, 1);
        cp_type.configure      (this,  1, 4, "RW", 0, 1'b0,    1, 1, 1);
        crc_type.configure     (this,  1, 5, "RW", 0, 1'b0,    1, 1, 1);
        crc_bypass.configure   (this,  1, 6, "RW", 0, 1'b0,    1, 1, 1);
        scram_en.configure     (this,  1, 7, "RW", 0, 1'b1,    1, 1, 1);
        tb_len_bytes.configure (this, 12, 8, "RW", 0, 12'd256, 1, 1, 1);
    endfunction
endclass

class nr_reg_cfg_scram extends uvm_reg;
    `uvm_object_utils(nr_reg_cfg_scram)
    rand uvm_reg_field rnti;
    rand uvm_reg_field n_id;
    rand uvm_reg_field cw_idx;
    rand uvm_reg_field scram_reinit_sym;

    function new(string name = "nr_reg_cfg_scram");
        super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
        rnti             = uvm_reg_field::type_id::create("rnti");
        n_id             = uvm_reg_field::type_id::create("n_id");
        cw_idx           = uvm_reg_field::type_id::create("cw_idx");
        scram_reinit_sym = uvm_reg_field::type_id::create("scram_reinit_sym");

        rnti.configure             (this, 16,  0, "RW", 0, 16'd1, 1, 1, 1);
        n_id.configure             (this, 10, 16, "RW", 0, 10'd0, 1, 1, 1);
        cw_idx.configure           (this,  1, 26, "RW", 0, 1'b0,  1, 1, 1);
        scram_reinit_sym.configure (this,  1, 31, "RW", 0, 1'b0,  1, 1, 1);
    endfunction
endclass

class nr_reg_cfg_grid extends uvm_reg;
    `uvm_object_utils(nr_reg_cfg_grid)
    rand uvm_reg_field start_rb;
    rand uvm_reg_field num_rb;
    rand uvm_reg_field num_syms;
    rand uvm_reg_field dmrs_sym_mask;

    function new(string name = "nr_reg_cfg_grid");
        super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
        start_rb      = uvm_reg_field::type_id::create("start_rb");
        num_rb        = uvm_reg_field::type_id::create("num_rb");
        num_syms      = uvm_reg_field::type_id::create("num_syms");
        dmrs_sym_mask = uvm_reg_field::type_id::create("dmrs_sym_mask");

        start_rb.configure      (this, 8,  0, "RW", 0, 8'd0, 1, 1, 1);
        num_rb.configure        (this, 8,  8, "RW", 0, 8'd4, 1, 1, 1);
        num_syms.configure      (this, 8, 16, "RW", 0, 8'd1, 1, 1, 1);
        dmrs_sym_mask.configure (this, 8, 24, "RW", 0, 8'd0, 1, 1, 1);
    endfunction
endclass

class nr_reg_status extends uvm_reg;
    `uvm_object_utils(nr_reg_status)
    uvm_reg_field busy;
    uvm_reg_field done;
    uvm_reg_field crc_active;
    uvm_reg_field ifft_active;
    uvm_reg_field cur_sym;
    uvm_reg_field fifo_lvl;

    function new(string name = "nr_reg_status");
        super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
        busy        = uvm_reg_field::type_id::create("busy");
        done        = uvm_reg_field::type_id::create("done");
        crc_active  = uvm_reg_field::type_id::create("crc_active");
        ifft_active = uvm_reg_field::type_id::create("ifft_active");
        cur_sym     = uvm_reg_field::type_id::create("cur_sym");
        fifo_lvl    = uvm_reg_field::type_id::create("fifo_lvl");

        busy.configure        (this, 1,  0, "RO", 1, 1'b0, 1, 0, 0);
        done.configure        (this, 1,  1, "RO", 1, 1'b0, 1, 0, 0);
        crc_active.configure  (this, 1,  2, "RO", 1, 1'b0, 1, 0, 0);
        ifft_active.configure (this, 1,  3, "RO", 1, 1'b0, 1, 0, 0);
        cur_sym.configure     (this, 8,  4, "RO", 1, 8'd0, 1, 0, 0);
        fifo_lvl.configure    (this, 8, 12, "RO", 1, 8'd0, 1, 0, 0);
    endfunction
endclass

class nr_reg_irq4 extends uvm_reg;
    `uvm_object_utils(nr_reg_irq4)
    rand uvm_reg_field bits;
    string access_mode = "RW";

    function new(string name = "nr_reg_irq4");
        super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
        bits = uvm_reg_field::type_id::create("bits");
        bits.configure(this, 4, 0, access_mode, (access_mode == "W1C"), 4'd0, 1, 1, 1);
    endfunction
endclass

class nr_reg_ro32 extends uvm_reg;
    `uvm_object_utils(nr_reg_ro32)
    uvm_reg_field val;
    bit [31:0] rst_val = 32'd0;

    function new(string name = "nr_reg_ro32");
        super.new(name, 32, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
        val = uvm_reg_field::type_id::create("val");
        val.configure(this, 32, 0, "RO", 1, rst_val, 1, 0, 1);
    endfunction
endclass

class nr_reg_block extends uvm_reg_block;
    `uvm_object_utils(nr_reg_block)

    rand nr_reg_ctrl      CTRL;
    rand nr_reg_cfg_slot  CFG_SLOT;
    rand nr_reg_cfg_scram CFG_SCRAM;
    rand nr_reg_cfg_grid  CFG_GRID;
    nr_reg_status         STATUS;
    rand nr_reg_irq4      IRQ_EN;
    rand nr_reg_irq4      IRQ_STAT;
    rand nr_reg_irq4      ERR_STAT;
    nr_reg_ro32           PKT_CNT;
    nr_reg_ro32           PERF_CYC;
    nr_reg_ro32           VERSION;

    uvm_reg_map           default_map;

    function new(string name = "nr_reg_block");
        super.new(name, UVM_NO_COVERAGE);
    endfunction

    virtual function void build();
        default_map = create_map("default_map", 8'h00, 4, UVM_LITTLE_ENDIAN, 1);
        add_hdl_path("u_csr");

        CTRL = nr_reg_ctrl::type_id::create("CTRL");
        CTRL.configure(this, null, "");
        CTRL.build();
        default_map.add_reg(CTRL, 8'h00, "RW");

        CFG_SLOT = nr_reg_cfg_slot::type_id::create("CFG_SLOT");
        CFG_SLOT.configure(this, null, "");
        CFG_SLOT.add_hdl_path_slice("cfg_slot_q", 0, 32);
        CFG_SLOT.build();
        default_map.add_reg(CFG_SLOT, 8'h04, "RW");

        CFG_SCRAM = nr_reg_cfg_scram::type_id::create("CFG_SCRAM");
        CFG_SCRAM.configure(this, null, "");
        CFG_SCRAM.add_hdl_path_slice("cfg_scram_q", 0, 32);
        CFG_SCRAM.build();
        default_map.add_reg(CFG_SCRAM, 8'h08, "RW");

        CFG_GRID = nr_reg_cfg_grid::type_id::create("CFG_GRID");
        CFG_GRID.configure(this, null, "");
        CFG_GRID.add_hdl_path_slice("cfg_grid_q", 0, 32);
        CFG_GRID.build();
        default_map.add_reg(CFG_GRID, 8'h0C, "RW");

        STATUS = nr_reg_status::type_id::create("STATUS");
        STATUS.configure(this, null, "");
        STATUS.build();
        default_map.add_reg(STATUS, 8'h10, "RO");

        IRQ_EN = nr_reg_irq4::type_id::create("IRQ_EN");
        IRQ_EN.access_mode = "RW";
        IRQ_EN.configure(this, null, "");
        IRQ_EN.add_hdl_path_slice("irq_en_q", 0, 4);
        IRQ_EN.build();
        default_map.add_reg(IRQ_EN, 8'h14, "RW");

        IRQ_STAT = nr_reg_irq4::type_id::create("IRQ_STAT");
        IRQ_STAT.access_mode = "W1C";
        IRQ_STAT.configure(this, null, "");
        IRQ_STAT.add_hdl_path_slice("irq_stat_q", 0, 4);
        IRQ_STAT.build();
        default_map.add_reg(IRQ_STAT, 8'h18, "RW");

        ERR_STAT = nr_reg_irq4::type_id::create("ERR_STAT");
        ERR_STAT.access_mode = "W1C";
        ERR_STAT.configure(this, null, "");
        ERR_STAT.add_hdl_path_slice("err_stat_q", 0, 4);
        ERR_STAT.build();
        default_map.add_reg(ERR_STAT, 8'h1C, "RW");

        PKT_CNT = nr_reg_ro32::type_id::create("PKT_CNT");
        PKT_CNT.rst_val = 32'd0;
        PKT_CNT.configure(this, null, "");
        PKT_CNT.add_hdl_path_slice("pkt_cnt_q", 0, 32);
        PKT_CNT.build();
        default_map.add_reg(PKT_CNT, 8'h20, "RO");

        PERF_CYC = nr_reg_ro32::type_id::create("PERF_CYC");
        PERF_CYC.rst_val = 32'd0;
        PERF_CYC.configure(this, null, "");
        PERF_CYC.add_hdl_path_slice("perf_cyc_q", 0, 32);
        PERF_CYC.build();
        default_map.add_reg(PERF_CYC, 8'h24, "RO");

        VERSION = nr_reg_ro32::type_id::create("VERSION");
        VERSION.rst_val = 32'h3547_0100;
        VERSION.configure(this, null, "");
        VERSION.build();
        default_map.add_reg(VERSION, 8'h28, "RO");

        // Exclude self-clearing/side-effect/W1C/RO registers from generic bit-bash & backdoor-access sweeps
        uvm_resource_db #(bit)::set({"REG::", CTRL.get_full_name()},     "NO_REG_BIT_BASH_TEST", 1);
        uvm_resource_db #(bit)::set({"REG::", CTRL.get_full_name()},     "NO_REG_ACCESS_TEST",   1);
        uvm_resource_db #(bit)::set({"REG::", STATUS.get_full_name()},   "NO_REG_BIT_BASH_TEST", 1);
        uvm_resource_db #(bit)::set({"REG::", STATUS.get_full_name()},   "NO_REG_ACCESS_TEST",   1);
        uvm_resource_db #(bit)::set({"REG::", IRQ_STAT.get_full_name()}, "NO_REG_BIT_BASH_TEST", 1);
        uvm_resource_db #(bit)::set({"REG::", IRQ_STAT.get_full_name()}, "NO_REG_ACCESS_TEST",   1);
        uvm_resource_db #(bit)::set({"REG::", ERR_STAT.get_full_name()}, "NO_REG_BIT_BASH_TEST", 1);
        uvm_resource_db #(bit)::set({"REG::", ERR_STAT.get_full_name()}, "NO_REG_ACCESS_TEST",   1);
        uvm_resource_db #(bit)::set({"REG::", PKT_CNT.get_full_name()},  "NO_REG_BIT_BASH_TEST", 1);
        uvm_resource_db #(bit)::set({"REG::", PKT_CNT.get_full_name()},  "NO_REG_ACCESS_TEST",   1);
        uvm_resource_db #(bit)::set({"REG::", PERF_CYC.get_full_name()}, "NO_REG_BIT_BASH_TEST", 1);
        uvm_resource_db #(bit)::set({"REG::", PERF_CYC.get_full_name()}, "NO_REG_ACCESS_TEST",   1);
        uvm_resource_db #(bit)::set({"REG::", VERSION.get_full_name()},  "NO_REG_BIT_BASH_TEST", 1);
        uvm_resource_db #(bit)::set({"REG::", VERSION.get_full_name()},  "NO_REG_ACCESS_TEST",   1);

        lock_model();
    endfunction
endclass
