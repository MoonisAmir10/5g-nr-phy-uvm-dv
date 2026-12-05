`timescale 1ns/1ps

interface smoke_if (input logic clk, input logic rst_n);
    logic        valid_i;
    logic [15:0] a_i;
    logic [15:0] b_i;
    logic        valid_o;
    logic [16:0] sum_o;
    logic        overflow_o;

    property p_valid_lat;
        @(posedge clk) disable iff (!rst_n) valid_i |=> valid_o;
    endproperty
    assert_valid_lat: assert property (p_valid_lat)
        else $error("SVA FAIL: valid_i not followed by valid_o");
endinterface

package smoke_uvm_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    import "DPI-C" function int smoke_dpi_add(input int a, input int b);

    class smoke_item extends uvm_sequence_item;
        rand bit [15:0] a;
        rand bit [15:0] b;
        bit      [16:0] sum;
        bit             overflow;

        `uvm_object_utils_begin(smoke_item)
            `uvm_field_int(a, UVM_ALL_ON)
            `uvm_field_int(b, UVM_ALL_ON)
            `uvm_field_int(sum, UVM_ALL_ON)
            `uvm_field_int(overflow, UVM_ALL_ON)
        `uvm_object_utils_end

        constraint c_corners {
            a dist { [16'h0000:16'h00FF] :/ 25, [16'h0100:16'h7FFF] :/ 25, [16'h8000:16'hFFFF] :/ 50 };
            b dist { [16'h0000:16'h00FF] :/ 25, [16'h0100:16'h7FFF] :/ 25, [16'h8000:16'hFFFF] :/ 50 };
        }

        function new(string name = "smoke_item");
            super.new(name);
        endfunction
    endclass

    class smoke_cov extends uvm_subscriber #(smoke_item);
        `uvm_component_utils(smoke_cov)
        smoke_item tx;

        covergroup cg_smoke;
            cp_a: coverpoint tx.a {
                bins low  = {[16'h0000:16'h00FF]};
                bins mid  = {[16'h0100:16'h7FFF]};
                bins high = {[16'h8000:16'hFFFF]};
            }
            cp_b: coverpoint tx.b {
                bins low  = {[16'h0000:16'h00FF]};
                bins mid  = {[16'h0100:16'h7FFF]};
                bins high = {[16'h8000:16'hFFFF]};
            }
            cp_ovf: coverpoint tx.overflow {
                bins no_ovf = {1'b0};
                bins ovf    = {1'b1};
            }
            cx_ab: cross cp_a, cp_b;
        endgroup

        function new(string name, uvm_component parent);
            super.new(name, parent);
            cg_smoke = new();
        endfunction

        function void write(smoke_item t);
            tx = t;
            cg_smoke.sample();
        endfunction
    endclass

    class smoke_uvm_test extends uvm_test;
        `uvm_component_utils(smoke_uvm_test)

        virtual smoke_if vif;
        smoke_cov cov;
        int checked_cnt;

        function new(string name = "smoke_uvm_test", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            cov = smoke_cov::type_id::create("cov", this);
            if (!uvm_config_db#(virtual smoke_if)::get(this, "", "vif", vif)) begin
                `uvm_fatal("NOVIF", "Missing smoke_if virtual interface")
            end
        endfunction

        task run_phase(uvm_phase phase);
            smoke_item item;
            int exp_sum;
            bit exp_ovf;

            phase.raise_objection(this);
            checked_cnt = 0;

            @(negedge vif.clk);
            vif.valid_i <= 1'b0;
            vif.a_i     <= 16'd0;
            vif.b_i     <= 16'd0;
            wait (vif.rst_n === 1'b1);

            for (int i = 0; i < 64; i++) begin
                item = smoke_item::type_id::create($sformatf("item_%0d", i));
                if (!item.randomize()) begin
                    `uvm_fatal("RANDERR", "Randomization failed")
                end
                @(negedge vif.clk);
                vif.valid_i <= 1'b1;
                vif.a_i     <= item.a;
                vif.b_i     <= item.b;

                @(posedge vif.clk);
                #1;
                exp_sum = smoke_dpi_add(int'(item.a), int'(item.b));
                exp_ovf = (exp_sum > 65535);

                if (vif.valid_o !== 1'b1 || int'(vif.sum_o) != exp_sum || vif.overflow_o !== exp_ovf) begin
                    `uvm_error("MISMATCH", $sformatf(
                        "a=%0h b=%0h got sum=%0h ovf=%0b, exp sum=%0h ovf=%0b",
                        item.a, item.b, vif.sum_o, vif.overflow_o, exp_sum, exp_ovf
                    ))
                end else begin
                    item.sum      = vif.sum_o;
                    item.overflow = vif.overflow_o;
                    cov.write(item);
                    checked_cnt++;
                end
            end

            @(negedge vif.clk);
            vif.valid_i <= 1'b0;
            @(posedge vif.clk);

            `uvm_info("SMOKE_PASS", $sformatf(
                "PASS [Phase 0 QuestaSim UVM 1.2 + DPI-C + SVA + UCDB Smoke]: %0d/64 checks, cov=%.1f%%",
                checked_cnt, cov.cg_smoke.get_inst_coverage()
            ), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass
endpackage

module tb_smoke_uvm;
    import uvm_pkg::*;
    import smoke_uvm_pkg::*;

    logic clk = 1'b0;
    logic rst_n = 1'b0;

    always #5 clk = ~clk;

    smoke_if sif (.clk(clk), .rst_n(rst_n));

    smoke_dut dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .valid_i    (sif.valid_i),
        .a_i        (sif.a_i),
        .b_i        (sif.b_i),
        .valid_o    (sif.valid_o),
        .sum_o      (sif.sum_o),
        .overflow_o (sif.overflow_o)
    );

    initial begin
        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        rst_n = 1'b1;
    end

    initial begin
        uvm_config_db#(virtual smoke_if)::set(null, "uvm_test_top", "vif", sif);
        run_test();
    end
endmodule
