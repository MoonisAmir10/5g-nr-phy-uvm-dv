// ============================================================================
// File: tb/uvm/env/nr_env_pkg.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM environment package combining predictor, scoreboard,
//              coverage collector, virtual sequencer, and environment.
// ============================================================================
package nr_env_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import axi4l_pkg::*;
    import axis_pkg::*;
    import nr_ral_pkg::*;

    `include "nr_slot_txn.sv"
    `include "nr_dpi_predictor.sv"
    `include "nr_scoreboard.sv"
    `include "nr_cov_collector.sv"
    `include "nr_virtual_sequencer.sv"
    `include "nr_phy_env.sv"
endpackage
