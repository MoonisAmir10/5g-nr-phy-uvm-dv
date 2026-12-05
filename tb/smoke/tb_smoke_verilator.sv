`timescale 1ns/1ps

module tb_smoke_verilator;
    import "DPI-C" function int smoke_dpi_add(input int a, input int b);

    logic        clk;
    logic        rst_n;
    logic        valid_i;
    logic [15:0] a_i;
    logic [15:0] b_i;
    logic        valid_o;
    logic [16:0] sum_o;
    logic        overflow_o;

    initial clk = 1'b0;
    always #5 clk = ~clk;

    smoke_dut dut (.*);

    property p_valid_lat;
        @(posedge clk) disable iff (!rst_n) valid_i |=> valid_o;
    endproperty
    assert property (p_valid_lat);

    initial begin
        int exp_sum;
        logic exp_ovf;
        logic [15:0] vec_a [0:5];
        logic [15:0] vec_b [0:5];
        int i;

        rst_n   = 1'b0;
        valid_i = 1'b0;
        a_i     = 16'd0;
        b_i     = 16'd0;
        vec_a = '{16'd0, 16'd15, 16'h8000, 16'hFFFF, 16'h1234, 16'hFFFF};
        vec_b = '{16'd0, 16'd27, 16'h8000, 16'h0001, 16'h4321, 16'hFFFF};

        repeat (3) @(posedge clk);
        rst_n = 1'b1;

        for (i = 0; i < 64; i++) begin
            @(negedge clk);
            valid_i = 1'b1;
            if (i < 6) begin
                a_i = vec_a[i];
                b_i = vec_b[i];
            end else begin
                a_i = 16'((i * 2053 + 131) & 32'hFFFF);
                b_i = 16'((i * 4099 + 523) & 32'hFFFF);
            end
            exp_sum = smoke_dpi_add(int'(a_i), int'(b_i));
            exp_ovf = (exp_sum > 65535);
            @(posedge clk);
            #1;
            assert (valid_o === 1'b1) else $fatal(1, "valid_o low at iter %0d", i);
            assert (int'(sum_o) == exp_sum) else $fatal(1, "sum_o=%0d exp=%0d", sum_o, exp_sum);
            assert (overflow_o === exp_ovf) else $fatal(1, "overflow_o=%0b exp=%0b", overflow_o, exp_ovf);
        end

        @(negedge clk);
        valid_i = 1'b0;
        @(posedge clk);
        #1;
        assert (valid_o === 1'b0) else $fatal(1, "valid_o stayed high");

        $display("PASS [Phase 0 WSL Verilator+DPI-C Smoke]: 64 vectors checked cleanly.");
        $finish;
    end
endmodule
