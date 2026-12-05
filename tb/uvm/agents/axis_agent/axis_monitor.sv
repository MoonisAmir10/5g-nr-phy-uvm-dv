// ============================================================================
// File: tb/uvm/agents/axis_agent/axis_monitor.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: AXI4-Stream monitor assembling valid+ready beats up to TLAST
//              and publishing full packet transactions to its analysis port.
// ============================================================================
class axis_monitor extends uvm_monitor;
    `uvm_component_utils(axis_monitor)

    virtual axis_if #(32, 8, 4).MON    vif;
    uvm_analysis_port #(axis_seq_item) ap;
    bit                                flush_req_q = 1'b0;

    function new(string name = "axis_monitor", uvm_component parent = null);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    // Clears any partial packet accumulated before a mid-slot soft reset
    function void flush();
        flush_req_q = 1'b1;
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual axis_if #(32, 8, 4).MON)::get(this, "", "mon_vif", vif)) begin
            `uvm_fatal("NOVIF", "axis_monitor missing virtual interface axis_if.MON")
        end
    endfunction

    task run_phase(uvm_phase phase);
        axis_seq_item cur_pkt;
        cur_pkt = axis_seq_item::type_id::create("cur_pkt");

        forever begin
            @(vif.mon_cb);
            if ((vif.rst_n !== 1'b1) || flush_req_q) begin
                cur_pkt     = axis_seq_item::type_id::create("cur_pkt");
                flush_req_q = 1'b0;
                if (vif.rst_n !== 1'b1) continue;
            end

            if (vif.mon_cb.tvalid && vif.mon_cb.tready) begin
                cur_pkt.words.push_back(vif.mon_cb.tdata);
                cur_pkt.keeps.push_back(vif.mon_cb.tkeep);
                cur_pkt.tusers.push_back(vif.mon_cb.tuser);

                if (vif.mon_cb.tlast) begin
                    ap.write(cur_pkt);
                    cur_pkt = axis_seq_item::type_id::create("cur_pkt");
                end
            end
        end
    endtask
endclass
