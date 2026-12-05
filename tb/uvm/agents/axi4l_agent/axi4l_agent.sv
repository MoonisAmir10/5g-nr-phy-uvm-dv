// ============================================================================
// File: tb/uvm/agents/axi4l_agent/axi4l_agent.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Complete active/passive AXI4-Lite UVM agent.
// ============================================================================
class axi4l_agent extends uvm_agent;
    `uvm_component_utils(axi4l_agent)

    axi4l_cfg                          cfg;
    axi4l_sequencer                    sqr;
    axi4l_driver                       drv;
    axi4l_monitor                      mon;
    uvm_analysis_port #(axi4l_seq_item) ap;

    function new(string name = "axi4l_agent", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(axi4l_cfg)::get(this, "", "cfg", cfg)) begin
            cfg = axi4l_cfg::type_id::create("cfg");
        end
        mon = axi4l_monitor::type_id::create("mon", this);
        if (cfg.is_active == UVM_ACTIVE) begin
            sqr = axi4l_sequencer::type_id::create("sqr", this);
            drv = axi4l_driver::type_id::create("drv", this);
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        ap = mon.ap;
        if (cfg.is_active == UVM_ACTIVE) begin
            drv.seq_item_port.connect(sqr.seq_item_export);
        end
    endfunction
endclass
