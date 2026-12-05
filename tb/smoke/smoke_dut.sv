`timescale 1ns/1ps

// Phase 0 Smoke DUT: 1-cycle registered adder with overflow detection
// Exercises both sequential datapath and conditional branch coverage.
module smoke_dut (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        valid_i,
    input  logic [15:0] a_i,
    input  logic [15:0] b_i,
    output logic        valid_o,
    output logic [16:0] sum_o,
    output logic        overflow_o
);
    logic [16:0] wide_sum;
    assign wide_sum = {1'b0, a_i} + {1'b0, b_i};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            valid_o    <= 1'b0;
            sum_o      <= 17'd0;
            overflow_o <= 1'b0;
        end else begin
            valid_o <= valid_i;
            if (valid_i) begin
                sum_o <= wide_sum;
                if (wide_sum > 17'h0_FFFF) begin
                    overflow_o <= 1'b1;
                end else begin
                    overflow_o <= 1'b0;
                end
            end else begin
                overflow_o <= 1'b0;
            end
        end
    end
endmodule
