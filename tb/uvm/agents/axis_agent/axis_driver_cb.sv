// ============================================================================
// File: tb/uvm/agents/axis_agent/axis_driver_cb.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM callback hook for injecting AXI4-Stream packet errors
//              (underflow truncation or overflow extension) in tests.
// ============================================================================
class axis_driver_cb extends uvm_callback;
    `uvm_object_utils(axis_driver_cb)

    function new(string name = "axis_driver_cb");
        super.new(name);
    endfunction

    virtual function void pre_drive_pkt(axis_seq_item item);
    endfunction
endclass
