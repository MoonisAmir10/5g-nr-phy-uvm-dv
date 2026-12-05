// ============================================================================
// File: tb/uvm/agents/axi4l_agent/axi4l_driver.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Synchronous AXI4-Lite master driver supporting concurrent or
//              skewed AW/W transfers and clean reset recovery.
// ============================================================================
class axi4l_driver extends uvm_driver #(axi4l_seq_item);
    `uvm_component_utils(axi4l_driver)

    virtual axi4l_if.DRV vif;
    axi4l_cfg            cfg;

    function new(string name = "axi4l_driver", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual axi4l_if.DRV)::get(this, "", "vif", vif)) begin
            `uvm_fatal("NOVIF", "axi4l_driver missing virtual interface axi4l_if.DRV")
        end
        if (!uvm_config_db #(axi4l_cfg)::get(this, "", "cfg", cfg)) begin
            cfg = axi4l_cfg::type_id::create("cfg");
        end
    endfunction

    task automatic idle_signals();
        vif.drv_cb.awaddr  <= 8'd0;
        vif.drv_cb.awvalid <= 1'b0;
        vif.drv_cb.wdata   <= 32'd0;
        vif.drv_cb.wstrb   <= 4'h0;
        vif.drv_cb.wvalid  <= 1'b0;
        vif.drv_cb.bready  <= 1'b0;
        vif.drv_cb.araddr  <= 8'd0;
        vif.drv_cb.arvalid <= 1'b0;
        vif.drv_cb.rready  <= 1'b0;
    endtask

    task automatic drive_write(axi4l_seq_item req);
        bit aw_done = 1'b0;
        bit w_done  = 1'b0;

        @(vif.drv_cb);
        vif.drv_cb.bready <= (req.bready_delay == 0);

        if (!req.skew_aw_w && !req.skew_w_before_aw) begin
            vif.drv_cb.awaddr  <= req.addr;
            vif.drv_cb.awvalid <= 1'b1;
            vif.drv_cb.wdata   <= req.data;
            vif.drv_cb.wstrb   <= req.wstrb;
            vif.drv_cb.wvalid  <= 1'b1;
            while (!(aw_done && w_done)) begin
                @(vif.drv_cb);
                if (!aw_done && vif.drv_cb.awready) begin
                    aw_done = 1'b1;
                    vif.drv_cb.awvalid <= 1'b0;
                end
                if (!w_done && vif.drv_cb.wready) begin
                    w_done = 1'b1;
                    vif.drv_cb.wvalid <= 1'b0;
                end
            end
        end else if (req.skew_aw_w) begin
            // Drive AW first, then delayed W
            vif.drv_cb.awaddr  <= req.addr;
            vif.drv_cb.awvalid <= 1'b1;
            while (1) begin
                @(vif.drv_cb);
                if (vif.drv_cb.awready) begin
                    vif.drv_cb.awvalid <= 1'b0;
                    break;
                end
            end
            repeat (req.w_delay_cycles) @(vif.drv_cb);
            vif.drv_cb.wdata  <= req.data;
            vif.drv_cb.wstrb  <= req.wstrb;
            vif.drv_cb.wvalid <= 1'b1;
            while (1) begin
                @(vif.drv_cb);
                if (vif.drv_cb.wready) begin
                    vif.drv_cb.wvalid <= 1'b0;
                    break;
                end
            end
        end else begin
            // Drive W first, then delayed AW (exercises w_hold_q in DUT)
            vif.drv_cb.wdata  <= req.data;
            vif.drv_cb.wstrb  <= req.wstrb;
            vif.drv_cb.wvalid <= 1'b1;
            while (1) begin
                @(vif.drv_cb);
                if (vif.drv_cb.wready) begin
                    vif.drv_cb.wvalid <= 1'b0;
                    break;
                end
            end
            repeat (req.w_delay_cycles) @(vif.drv_cb);
            vif.drv_cb.awaddr  <= req.addr;
            vif.drv_cb.awvalid <= 1'b1;
            while (1) begin
                @(vif.drv_cb);
                if (vif.drv_cb.awready) begin
                    vif.drv_cb.awvalid <= 1'b0;
                    break;
                end
            end
        end

        while (!vif.drv_cb.bvalid) begin
            @(vif.drv_cb);
        end
        if (req.bready_delay > 0) begin
            repeat (req.bready_delay) @(vif.drv_cb);
            vif.drv_cb.bready <= 1'b1;
            @(vif.drv_cb);
        end
        req.resp = vif.drv_cb.bresp;
        vif.drv_cb.bready <= 1'b0;
    endtask

    task automatic drive_read(axi4l_seq_item req);
        @(vif.drv_cb);
        vif.drv_cb.araddr  <= req.addr;
        vif.drv_cb.arvalid <= 1'b1;
        vif.drv_cb.rready  <= (req.rready_delay == 0);

        while (1) begin
            @(vif.drv_cb);
            if (vif.drv_cb.arready) begin
                vif.drv_cb.arvalid <= 1'b0;
                break;
            end
        end

        while (!vif.drv_cb.rvalid) begin
            @(vif.drv_cb);
        end
        if (req.rready_delay > 0) begin
            repeat (req.rready_delay) @(vif.drv_cb);
            vif.drv_cb.rready <= 1'b1;
            @(vif.drv_cb);
        end
        req.data = vif.drv_cb.rdata;
        req.resp = vif.drv_cb.rresp;
        vif.drv_cb.rready <= 1'b0;
    endtask

    task run_phase(uvm_phase phase);
        axi4l_seq_item req;
        idle_signals();
        wait (vif.rst_n === 1'b1);
        @(vif.drv_cb);

        forever begin
            seq_item_port.get_next_item(req);
            if (vif.rst_n !== 1'b1) begin
                idle_signals();
                wait (vif.rst_n === 1'b1);
                @(vif.drv_cb);
            end
            if (req.is_write) begin
                drive_write(req);
            end else begin
                drive_read(req);
            end
            seq_item_port.item_done();
        end
    endtask
endclass
