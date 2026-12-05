// ============================================================================
// File: tb/uvm/agents/axi4l_agent/axi4l_monitor.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Non-intrusive AXI4-Lite monitor capturing completed read and
//              write transactions (supporting skewed AW/W) onto analysis port.
// ============================================================================
class axi4l_monitor extends uvm_monitor;
    `uvm_component_utils(axi4l_monitor)

    virtual axi4l_if.MON                  vif;
    uvm_analysis_port #(axi4l_seq_item)   ap;

    function new(string name = "axi4l_monitor", uvm_component parent = null);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual axi4l_if.MON)::get(this, "", "vif", vif)) begin
            `uvm_fatal("NOVIF", "axi4l_monitor missing virtual interface axi4l_if.MON")
        end
    endfunction

    task run_phase(uvm_phase phase);
        bit [7:0]  aw_q[$];
        bit [31:0] wdata_q[$];
        bit [3:0]  wstrb_q[$];
        bit [7:0]  ar_q[$];

        forever begin
            @(vif.mon_cb);
            if (vif.rst_n !== 1'b1) begin
                aw_q.delete();
                wdata_q.delete();
                wstrb_q.delete();
                ar_q.delete();
                continue;
            end

            if (vif.mon_cb.awvalid && vif.mon_cb.awready) begin
                aw_q.push_back(vif.mon_cb.awaddr);
            end
            if (vif.mon_cb.wvalid && vif.mon_cb.wready) begin
                wdata_q.push_back(vif.mon_cb.wdata);
                wstrb_q.push_back(vif.mon_cb.wstrb);
            end
            if (vif.mon_cb.bvalid && vif.mon_cb.bready) begin
                if ((aw_q.size() > 0) && (wdata_q.size() > 0)) begin
                    axi4l_seq_item tr = axi4l_seq_item::type_id::create("wr_tr");
                    tr.is_write = 1'b1;
                    tr.addr     = aw_q.pop_front();
                    tr.data     = wdata_q.pop_front();
                    tr.wstrb    = wstrb_q.pop_front();
                    tr.resp     = vif.mon_cb.bresp;
                    ap.write(tr);
                end
            end

            if (vif.mon_cb.arvalid && vif.mon_cb.arready) begin
                ar_q.push_back(vif.mon_cb.araddr);
            end
            if (vif.mon_cb.rvalid && vif.mon_cb.rready) begin
                if (ar_q.size() > 0) begin
                    axi4l_seq_item tr = axi4l_seq_item::type_id::create("rd_tr");
                    tr.is_write = 1'b0;
                    tr.addr     = ar_q.pop_front();
                    tr.data     = vif.mon_cb.rdata;
                    tr.wstrb    = 4'h0;
                    tr.resp     = vif.mon_cb.rresp;
                    ap.write(tr);
                end
            end
        end
    endtask
endclass
