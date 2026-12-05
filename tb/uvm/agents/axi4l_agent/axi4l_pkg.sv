// ============================================================================
// File: tb/uvm/agents/axi4l_agent/axi4l_pkg.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM package for reusable AXI4-Lite agent components.
// ============================================================================
package axi4l_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    `include "axi4l_seq_item.sv"
    `include "axi4l_cfg.sv"
    `include "axi4l_sequencer.sv"
    `include "axi4l_driver.sv"
    `include "axi4l_monitor.sv"
    `include "axi4l_agent.sv"
endpackage
