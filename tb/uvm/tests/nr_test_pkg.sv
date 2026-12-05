// ============================================================================
// File: tb/uvm/tests/nr_test_pkg.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM test & sequence package.
// ============================================================================
package nr_test_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import axi4l_pkg::*;
    import axis_pkg::*;
    import nr_ral_pkg::*;
    import nr_env_pkg::*;

    `include "nr_vseqs.sv"
    `include "nr_tests.sv"
endpackage
