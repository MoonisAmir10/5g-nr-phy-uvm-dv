// ============================================================================
// File: tb/uvm/agents/axi4l_agent/axi4l_cfg.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Configuration object for reusable AXI4-Lite agent.
// ============================================================================
class axi4l_cfg extends uvm_object;
    uvm_active_passive_enum is_active = UVM_ACTIVE;
    bit                     allow_random_skew = 1'b0;

    `uvm_object_utils_begin(axi4l_cfg)
        `uvm_field_enum(uvm_active_passive_enum, is_active, UVM_ALL_ON)
        `uvm_field_int(allow_random_skew, UVM_ALL_ON)
    `uvm_object_utils_end

    function new(string name = "axi4l_cfg");
        super.new(name);
    endfunction
endclass
