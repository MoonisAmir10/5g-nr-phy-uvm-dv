// ============================================================================
// File: tb/uvm/ral/nr_ral_pkg.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM RAL package importing axi4l_pkg and exposing nr_reg_block
//              and nr_reg_adapter.
// ============================================================================
package nr_ral_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import axi4l_pkg::*;

    `include "nr_reg_model.sv"
    `include "nr_reg_adapter.sv"
endpackage
