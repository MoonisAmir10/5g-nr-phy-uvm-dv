// ============================================================================
// File: rtl/common/axis_skid_buf.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Elastic 2-entry AXI4-Stream skid buffer decoupling combinational
//              ready/valid paths while preserving exact beat ordering and TLAST.
// ============================================================================
module axis_skid_buf #(
    parameter int WIDTH = 40
) (
    input  logic             clk,
    input  logic             rst_n,
    input  logic             clear_i,

    // Upstream slave interface
    input  logic             s_valid,
    output logic             s_ready,
    input  logic [WIDTH-1:0] s_data,
    input  logic             s_last,

    // Downstream master interface
    output logic             m_valid,
    input  logic             m_ready,
    output logic [WIDTH-1:0] m_data,
    output logic             m_last,

    output logic [1:0]       level_o
);
    logic             skid_valid;
    logic [WIDTH-1:0] skid_data;
    logic             skid_last;

    // Accept upstream whenever the skid register is empty (2-deep elasticity)
    assign s_ready = !skid_valid;
    assign level_o = (m_valid ? 2'd1 : 2'd0) + (skid_valid ? 2'd1 : 2'd0);

    always_ff @(posedge clk) begin
        if (!rst_n || clear_i) begin
            m_valid    <= 1'b0;
            m_data     <= '0;
            m_last     <= 1'b0;
            skid_valid <= 1'b0;
            skid_data  <= '0;
            skid_last  <= 1'b0;
        end else begin
            if (!m_valid) begin
                // Output register empty: load directly from upstream
                if (s_valid && s_ready) begin
                    m_valid <= 1'b1;
                    m_data  <= s_data;
                    m_last  <= s_last;
                end
            end else if (m_ready) begin
                // Downstream consumes current output beat this cycle
                if (skid_valid) begin
                    m_valid    <= 1'b1;
                    m_data     <= skid_data;
                    m_last     <= skid_last;
`ifdef BUG_AXIS_STALL_DUP
                    // Intentional DV mutation: fail to drain skid_valid flag, duplicating beat
                    skid_valid <= 1'b1;
`else
                    skid_valid <= 1'b0;
`endif
                end else if (s_valid && s_ready) begin
                    m_valid <= 1'b1;
                    m_data  <= s_data;
                    m_last  <= s_last;
                end else begin
                    m_valid <= 1'b0;
                end
            end else begin
                // Downstream stalled: capture one incoming beat into skid buffer
                if (s_valid && s_ready) begin
                    skid_valid <= 1'b1;
                    skid_data  <= s_data;
                    skid_last  <= s_last;
                end
            end
        end
    end

endmodule
