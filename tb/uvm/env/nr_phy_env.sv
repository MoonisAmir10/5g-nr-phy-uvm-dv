// ============================================================================
// File: tb/uvm/env/nr_phy_env.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Top-level UVM verification environment connecting AXI4-Lite,
//              AXI4-S TX/RX agents, RAL, DPI-C predictor, scoreboard & coverage.
// ============================================================================
class nr_phy_env extends uvm_env;
    `uvm_component_utils(nr_phy_env)

    axi4l_agent          axil_agt;
    axis_agent           tx_agt;
    axis_agent           rx_agt;

    axi4l_cfg            axil_cfg;
    axis_cfg             tx_cfg;
    axis_cfg             rx_cfg;

    nr_reg_block         reg_model;
    nr_reg_adapter       reg_adapter;
    uvm_reg_predictor #(axi4l_seq_item) reg_predictor;

    nr_dpi_predictor     dpi_pred;
    nr_scoreboard        sb;
    nr_cov_collector     cov;
    nr_virtual_sequencer v_sqr;

    virtual nr_misc_if   misc_vif;

    function new(string name = "nr_phy_env", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        if (!uvm_config_db #(virtual nr_misc_if)::get(this, "", "misc_vif", misc_vif)) begin
            `uvm_fatal("NOVIF", "nr_phy_env missing nr_misc_if")
        end

        axil_cfg = axi4l_cfg::type_id::create("axil_cfg");
        axil_cfg.is_active = UVM_ACTIVE;
        uvm_config_db #(axi4l_cfg)::set(this, "axil_agt*", "cfg", axil_cfg);

        tx_cfg = axis_cfg::type_id::create("tx_cfg");
        tx_cfg.is_active = UVM_ACTIVE;
        tx_cfg.is_master = 1'b1;
        uvm_config_db #(axis_cfg)::set(this, "tx_agt*", "cfg", tx_cfg);

        rx_cfg = axis_cfg::type_id::create("rx_cfg");
        rx_cfg.is_active     = UVM_ACTIVE;
        rx_cfg.is_master     = 1'b0; // Reactive slave driving TREADY
        rx_cfg.stall_profile = 0;
        uvm_config_db #(axis_cfg)::set(this, "rx_agt*", "cfg", rx_cfg);

        axil_agt = axi4l_agent::type_id::create("axil_agt", this);
        tx_agt   = axis_agent::type_id::create("tx_agt", this);
        rx_agt   = axis_agent::type_id::create("rx_agt", this);

        reg_model = nr_reg_block::type_id::create("reg_model");
        reg_model.build();
        reg_adapter   = nr_reg_adapter::type_id::create("reg_adapter");
        reg_predictor = uvm_reg_predictor #(axi4l_seq_item)::type_id::create("reg_predictor", this);

        dpi_pred = nr_dpi_predictor::type_id::create("dpi_pred", this);
        sb       = nr_scoreboard::type_id::create("sb", this);
        cov      = nr_cov_collector::type_id::create("cov", this);
        v_sqr    = nr_virtual_sequencer::type_id::create("v_sqr", this);
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);

        // RAL connections
        reg_model.default_map.set_sequencer(axil_agt.sqr, reg_adapter);
        reg_predictor.map     = reg_model.default_map;
        reg_predictor.adapter = reg_adapter;
        axil_agt.ap.connect(reg_predictor.bus_in);

        // Predictor, Scoreboard & Coverage wiring
        axil_agt.ap.connect(dpi_pred.axil_imp);
        tx_agt.ap.connect(dpi_pred.tx_imp);
        dpi_pred.pred_ap.connect(sb.exp_imp);
        rx_agt.ap.connect(sb.act_imp);
        dpi_pred.cov_ap.connect(cov.analysis_export);

        dpi_pred.rx_cfg_ref = rx_cfg;
        sb.pred_ref         = dpi_pred;

        // Virtual sequencer handles
        v_sqr.axil_sqr   = axil_agt.sqr;
        v_sqr.tx_sqr     = tx_agt.sqr;
        v_sqr.reg_model  = reg_model;
        v_sqr.rx_cfg     = rx_cfg;
        v_sqr.tx_drv_ref = tx_agt.drv;
        v_sqr.rx_mon_ref = rx_agt.mon;
        v_sqr.pred_ref   = dpi_pred;
        v_sqr.sb_ref     = sb;
        v_sqr.misc_vif   = misc_vif;
    endfunction
endclass
