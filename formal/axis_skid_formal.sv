// ============================================================================
// File: formal/axis_skid_formal.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Formal verification harness for axis_skid_buf proving
//              AXI4-Stream source/sink stability, FIFO conservation,
//              exact payload/TLAST preservation, and no stall duplication.
// ============================================================================
module axis_skid_formal (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear_i,
    input  logic        s_valid,
    input  logic [39:0] s_data,
    input  logic        s_last,
    input  logic        m_ready
);
    logic        s_ready;
    logic        m_valid;
    logic [39:0] m_data;
    logic        m_last;
    logic [1:0]  level_o;

    axis_skid_buf #(.WIDTH(40)) u_dut (
        .clk     (clk),
        .rst_n   (rst_n),
        .clear_i (clear_i),
        .s_valid (s_valid),
        .s_ready (s_ready),
        .s_data  (s_data),
        .s_last  (s_last),
        .m_valid (m_valid),
        .m_ready (m_ready),
        .m_data  (m_data),
        .m_last  (m_last),
        .level_o (level_o)
    );

    logic        f_past_valid;
    logic [7:0]  in_cnt, out_cnt;
    logic [40:0] shadow_mem [0:3];
    logic [1:0]  wr_ptr, rd_ptr;

    initial f_past_valid = 1'b0;

    always_ff @(posedge clk) begin
        f_past_valid <= 1'b1;
    end

    // Formal environment assumptions
    always_comb begin
        if (!f_past_valid) begin
            assume (!rst_n);
        end else begin
            assume (rst_n);
        end
    end

    always_ff @(posedge clk) begin
        if (f_past_valid) begin
            // Constrain upstream AXI4-Stream source to hold data stable while stalled
            if ($past(rst_n) && !$past(clear_i) && !clear_i && $past(s_valid && !s_ready)) begin
                assume (s_valid);
                assume (s_data == $past(s_data));
                assume (s_last == $past(s_last));
            end
        end
    end

    // Reference shadow scoreboard FIFO
    logic [7:0] in_cnt_next, out_cnt_next;
    assign in_cnt_next  = (!rst_n || clear_i) ? 8'd0 : (in_cnt  + ((s_valid && s_ready) ? 8'd1 : 8'd0));
    assign out_cnt_next = (!rst_n || clear_i) ? 8'd0 : (out_cnt + ((m_valid && m_ready) ? 8'd1 : 8'd0));

    always_ff @(posedge clk) begin
        if (!rst_n || clear_i) begin
            in_cnt  <= 8'd0;
            out_cnt <= 8'd0;
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
        end else begin
            if (s_valid && s_ready) begin
                shadow_mem[wr_ptr] <= {s_last, s_data};
                wr_ptr <= wr_ptr + 2'd1;
                in_cnt <= in_cnt + 8'd1;
            end
            if (m_valid && m_ready) begin
                rd_ptr  <= rd_ptr + 2'd1;
                out_cnt <= out_cnt + 8'd1;
            end
        end
    end

    // Safety & Protocol Invariants
    always_ff @(posedge clk) begin
        if (f_past_valid && $past(rst_n) && !$past(clear_i)) begin
            // Conservation: output never exceeds input, occupancy strictly <= 2
            assert (in_cnt >= out_cnt);
            assert ((in_cnt - out_cnt) <= 8'd2);
            assert (level_o == 2'(in_cnt - out_cnt));
            assert (m_valid == (in_cnt != out_cnt));
            assert (s_ready == ((in_cnt - out_cnt) < 8'd2));

            // Exact payload & TLAST preservation
            if (m_valid) begin
                assert ({m_last, m_data} == shadow_mem[rd_ptr]);
            end

            // AXI4-Stream stability on downstream backpressure
            if (!clear_i && $past(rst_n) && $past(!$past(clear_i)) && $past(m_valid && !m_ready)) begin
                assert (m_valid);
                assert (m_data == $past(m_data));
                assert (m_last == $past(m_last));
            end
        end
    end

endmodule
