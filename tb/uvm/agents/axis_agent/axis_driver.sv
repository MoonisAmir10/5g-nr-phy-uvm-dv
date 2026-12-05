// ============================================================================
// File: tb/uvm/agents/axis_agent/axis_driver.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Dual-role AXI4-Stream driver acting as packet master (with
//              bubble injection & callbacks) or reactive TREADY slave.
// ============================================================================
class axis_driver extends uvm_driver #(axis_seq_item);
    `uvm_component_utils(axis_driver)
    `uvm_register_cb(axis_driver, axis_driver_cb)

    virtual axis_if #(32, 8, 4).MST mst_vif;
    virtual axis_if #(32, 8, 4).SLV slv_vif;
    axis_cfg                        cfg;

    function new(string name = "axis_driver", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(axis_cfg)::get(this, "", "cfg", cfg)) begin
            cfg = axis_cfg::type_id::create("cfg");
        end
        if (cfg.is_master) begin
            if (!uvm_config_db #(virtual axis_if #(32, 8, 4).MST)::get(this, "", "mst_vif", mst_vif)) begin
                `uvm_fatal("NOVIF", "axis_driver (master) missing axis_if.MST")
            end
        end else begin
            if (!uvm_config_db #(virtual axis_if #(32, 8, 4).SLV)::get(this, "", "slv_vif", slv_vif)) begin
                `uvm_fatal("NOVIF", "axis_driver (slave) missing axis_if.SLV")
            end
        end
    endfunction

    task automatic drive_master();
        axis_seq_item req;
        mst_vif.mst_cb.tvalid <= 1'b0;
        mst_vif.mst_cb.tdata  <= 32'd0;
        mst_vif.mst_cb.tkeep  <= 4'hF;
        mst_vif.mst_cb.tuser  <= 8'd0;
        mst_vif.mst_cb.tlast  <= 1'b0;

        wait (mst_vif.rst_n === 1'b1);
        @(mst_vif.mst_cb);

        forever begin
            seq_item_port.get_next_item(req);
            `uvm_do_callbacks(axis_driver, axis_driver_cb, pre_drive_pkt(req))

            for (int i = 0; i < req.words.size(); i++) begin
                if (req.idle_pct > 0 && ($urandom_range(0, 99) < int'(req.idle_pct))) begin
                    mst_vif.mst_cb.tvalid <= 1'b0;
                    mst_vif.mst_cb.tlast  <= 1'b0;
                    @(mst_vif.mst_cb);
                end

                mst_vif.mst_cb.tvalid <= 1'b1;
                mst_vif.mst_cb.tdata  <= req.words[i];
                mst_vif.mst_cb.tkeep  <= (i < req.keeps.size())  ? req.keeps[i]  : 4'hF;
                mst_vif.mst_cb.tuser  <= (i < req.tusers.size()) ? req.tusers[i] : 8'd0;
                mst_vif.mst_cb.tlast  <= (i == (req.words.size() - 1));

                while (1) begin
                    @(mst_vif.mst_cb);
                    if (mst_vif.rst_n !== 1'b1) break;
                    if (mst_vif.mst_cb.tready === 1'b1) break;
                end
                if (mst_vif.rst_n !== 1'b1) break;
            end

            mst_vif.mst_cb.tvalid <= 1'b0;
            mst_vif.mst_cb.tlast  <= 1'b0;
            seq_item_port.item_done();
        end
    endtask

    task automatic drive_reactive_slave();
        int burst_cnt = 0;
        slv_vif.slv_cb.tready <= 1'b1;
        forever begin
            @(slv_vif.slv_cb);
            if (slv_vif.rst_n !== 1'b1) begin
                slv_vif.slv_cb.tready <= 1'b0;
                burst_cnt = 0;
            end else begin
                case (cfg.stall_profile)
                    0: begin
                        slv_vif.slv_cb.tready <= 1'b1;
                        burst_cnt = 0;
                    end
                    1: slv_vif.slv_cb.tready <= ($urandom_range(0, 99) >= 25);
                    2: slv_vif.slv_cb.tready <= ($urandom_range(0, 99) >= 75);
                    3: begin
                        // Deterministic bursty heavy stall: 16 cycles deasserted, 2 cycles asserted
                        slv_vif.slv_cb.tready <= (burst_cnt >= 16);
                        burst_cnt = (burst_cnt == 17) ? 0 : (burst_cnt + 1);
                    end
                    default: slv_vif.slv_cb.tready <= ($urandom_range(0, 99) >= 75);
                endcase
            end
        end
    endtask

    task run_phase(uvm_phase phase);
        if (cfg.is_master) begin
            drive_master();
        end else begin
            drive_reactive_slave();
        end
    endtask
endclass
