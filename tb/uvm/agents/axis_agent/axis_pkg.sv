// ============================================================================
// File: tb/uvm/agents/axis_agent/axis_pkg.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM package for reusable AXI4-Stream agent components.
// ============================================================================
package axis_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    `include "axis_seq_item.sv"
    `include "axis_cfg.sv"
    `include "axis_driver_cb.sv"
    `include "axis_sequencer.sv"
    `include "axis_driver.sv"
    `include "axis_monitor.sv"
    `include "axis_agent.sv"
endpackage
