// ============================================================================
// File: tb/uvm/env/nr_virtual_sequencer.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Central UVM virtual sequencer coordinating RAL register block,
//              AXI4-Stream TB master sequencer, RX stall profile, and misc VIF.
// ============================================================================
class nr_virtual_sequencer extends uvm_sequencer;
    `uvm_component_utils(nr_virtual_sequencer)

    axi4l_sequencer   axil_sqr;
    axis_sequencer    tx_sqr;
    nr_reg_block      reg_model;
    axis_cfg          rx_cfg;
    axis_driver       tx_drv_ref;
    axis_monitor      rx_mon_ref;
    nr_dpi_predictor  pred_ref;
    nr_scoreboard     sb_ref;
    virtual nr_misc_if misc_vif;

    function new(string name = "nr_virtual_sequencer", uvm_component parent = null);
        super.new(name, parent);
    endfunction
endclass
