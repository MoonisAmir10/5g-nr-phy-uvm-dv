// ============================================================================
// File: tb/uvm/tests/nr_tests.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM 1.2 test classes (nr_ral_test, nr_directed_phy_test,
//              nr_rand_stress_test, nr_error_corner_test).
// ============================================================================
class nr_base_test extends uvm_test;
    `uvm_component_utils(nr_base_test)

    nr_phy_env env;

    function new(string name = "nr_base_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = nr_phy_env::type_id::create("env", this);
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
        super.end_of_elaboration_phase(phase);
        env.reg_model.set_hdl_path_root("tb_nr_pdsch_uvm_top.u_dut.u_csr");
    endfunction

    task automatic wait_for_reset_release();
        wait (env.misc_vif.rst_n === 1'b1);
        repeat (3) @(env.misc_vif.mon_cb);
    endtask
endclass

class nr_ral_test extends nr_base_test;
    `uvm_component_utils(nr_ral_test)

    function new(string name = "nr_ral_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        nr_ral_vseq seq;
        phase.raise_objection(this);
        wait_for_reset_release();
        seq = nr_ral_vseq::type_id::create("seq");
        seq.start(env.v_sqr);
        repeat (5) @(env.misc_vif.mon_cb);
        phase.drop_objection(this);
    endtask
endclass

class nr_directed_phy_test extends nr_base_test;
    `uvm_component_utils(nr_directed_phy_test)

    function new(string name = "nr_directed_phy_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        nr_directed_phy_vseq seq;
        phase.raise_objection(this);
        wait_for_reset_release();
        seq = nr_directed_phy_vseq::type_id::create("seq");
        seq.start(env.v_sqr);
        repeat (10) @(env.misc_vif.mon_cb);
        phase.drop_objection(this);
    endtask
endclass

class nr_rand_stress_test extends nr_base_test;
    `uvm_component_utils(nr_rand_stress_test)

    function new(string name = "nr_rand_stress_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        nr_rand_stress_vseq seq;
        phase.raise_objection(this);
        wait_for_reset_release();
        seq = nr_rand_stress_vseq::type_id::create("seq");
        seq.start(env.v_sqr);
        repeat (10) @(env.misc_vif.mon_cb);
        phase.drop_objection(this);
    endtask
endclass

class nr_error_corner_test extends nr_base_test;
    `uvm_component_utils(nr_error_corner_test)

    function new(string name = "nr_error_corner_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        nr_error_corner_vseq seq;
        phase.raise_objection(this);
        wait_for_reset_release();
        seq = nr_error_corner_vseq::type_id::create("seq");
        seq.start(env.v_sqr);
        repeat (10) @(env.misc_vif.mon_cb);
        phase.drop_objection(this);
    endtask
endclass

class nr_cdv_closure_test extends nr_base_test;
    `uvm_component_utils(nr_cdv_closure_test)

    function new(string name = "nr_cdv_closure_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    task run_phase(uvm_phase phase);
        nr_cdv_closure_vseq seq;
        phase.raise_objection(this);
        wait_for_reset_release();
        seq = nr_cdv_closure_vseq::type_id::create("seq");
        seq.start(env.v_sqr);
        repeat (10) @(env.misc_vif.mon_cb);
        phase.drop_objection(this);
    endtask
endclass
