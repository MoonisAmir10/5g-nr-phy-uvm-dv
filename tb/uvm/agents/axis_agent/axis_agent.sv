// ============================================================================
// File: tb/uvm/agents/axis_agent/axis_agent.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Reusable active/passive master or reactive-slave AXI4-S agent.
// ============================================================================
class axis_agent extends uvm_agent;
    `uvm_component_utils(axis_agent)

    axis_cfg                           cfg;
    axis_sequencer                     sqr;
    axis_driver                        drv;
    axis_monitor                       mon;
    uvm_analysis_port #(axis_seq_item) ap;

    function new(string name = "axis_agent", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(axis_cfg)::get(this, "", "cfg", cfg)) begin
            cfg = axis_cfg::type_id::create("cfg");
        end
        mon = axis_monitor::type_id::create("mon", this);
        if (cfg.is_active == UVM_ACTIVE) begin
            drv = axis_driver::type_id::create("drv", this);
            if (cfg.is_master) begin
                sqr = axis_sequencer::type_id::create("sqr", this);
            end
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        ap = mon.ap;
        if ((cfg.is_active == UVM_ACTIVE) && cfg.is_master) begin
            drv.seq_item_port.connect(sqr.seq_item_export);
        end
    endfunction
endclass
