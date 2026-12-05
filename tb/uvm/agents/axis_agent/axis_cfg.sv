// ============================================================================
// File: tb/uvm/agents/axis_agent/axis_cfg.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Dual-role AXI4-Stream configuration (master vs reactive slave)
//              plus downstream TREADY stall profile (0=none, 1=light, 2=heavy).
// ============================================================================
class axis_cfg extends uvm_object;
    uvm_active_passive_enum is_active     = UVM_ACTIVE;
    bit                     is_master     = 1'b1;
    int unsigned            stall_profile = 0; // 0: 0%, 1: ~25%, 2: ~75%

    `uvm_object_utils_begin(axis_cfg)
        `uvm_field_enum(uvm_active_passive_enum, is_active, UVM_ALL_ON)
        `uvm_field_int(is_master,     UVM_ALL_ON)
        `uvm_field_int(stall_profile, UVM_ALL_ON)
    `uvm_object_utils_end

    function new(string name = "axis_cfg");
        super.new(name);
    endfunction
endclass
