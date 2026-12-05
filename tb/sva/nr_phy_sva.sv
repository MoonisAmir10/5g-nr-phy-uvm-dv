// ============================================================================
// File: tb/sva/nr_phy_sva.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Bound PHY-level SVA checks inside nr_pdsch_tx_top verifying
//              START_SLOT/BUSY/SOFT_RST control transitions, exact IQ+CP beat
//              length vs 3GPP numerology, and TUSER[7] slot_start alignment.
// ============================================================================
module nr_phy_sva (
    input logic       clk,
    input logic       rst_n,
    input logic       start_slot_pulse,
    input logic       soft_rst_pulse,
    input logic       slot_busy_q,
    input logic       slot_done_pulse,
    input logic       loopback_bypass,
    input logic [2:0] dbg_tap_sel,
    input logic [1:0] fft_size,
    input logic       cp_type,
    input logic [7:0] num_syms,
    input logic       m_axis_iq_tvalid,
    input logic       m_axis_iq_tready,
    input logic       m_axis_iq_tlast,
    input logic [7:0] m_axis_iq_tuser,
    input logic       irq_o
);
    import nr_phy_pkg::*;

    logic        track_iq_q;
    logic [15:0] exp_beats_q;
    logic [15:0] obs_beats_q;

    function automatic logic [15:0] calc_slot_iq_beats(
        input logic [1:0] fsz,
        input logic       cpt,
        input logic [7:0] nsyms
    );
        logic [31:0] acc;
        logic [31:0] nfft;
        acc  = 32'd0;
        nfft = fft_bins_fn(fsz);
        for (int s = 0; s < 14; s++) begin
            if (s < 32'(nsyms)) begin
                acc = acc + nfft + cp_len_fn(fsz, cpt, 4'(s));
            end
        end
        calc_slot_iq_beats = acc[15:0];
    endfunction

    always_ff @(posedge clk) begin
        if (!rst_n || soft_rst_pulse) begin
            track_iq_q  <= 1'b0;
            exp_beats_q <= 16'd0;
            obs_beats_q <= 16'd0;
        end else if (start_slot_pulse) begin
            track_iq_q  <= (!loopback_bypass && (dbg_tap_sel == TAP_IQ_OUT));
            exp_beats_q <= calc_slot_iq_beats(fft_size, cp_type, num_syms);
            obs_beats_q <= 16'd0;
        end else if (track_iq_q && m_axis_iq_tvalid && m_axis_iq_tready) begin
            if (m_axis_iq_tlast) begin
                track_iq_q <= 1'b0;
            end
            obs_beats_q <= obs_beats_q + 16'd1;
        end
    end

    a_phy_irq_known: assert property (@(posedge clk) disable iff (!rst_n) !$isunknown(irq_o))
        else $error("[NR_PHY_SVA] irq_o went X/Z");

    a_phy_start_sets_busy: assert property (
        @(posedge clk) disable iff (!rst_n)
        (start_slot_pulse && !soft_rst_pulse) |=> slot_busy_q
    ) else $error("[NR_PHY_SVA] START_SLOT failed to set BUSY");

    a_phy_softrst_clears_busy: assert property (
        @(posedge clk) disable iff (!rst_n)
        soft_rst_pulse |=> !slot_busy_q
    ) else $error("[NR_PHY_SVA] SOFT_RST failed to clear BUSY");

    a_phy_done_only_when_busy: assert property (
        @(posedge clk) disable iff (!rst_n || soft_rst_pulse)
        slot_done_pulse |-> slot_busy_q
    ) else $error("[NR_PHY_SVA] slot_done_pulse fired while idle");

    a_phy_iq_exact_len: assert property (
        @(posedge clk) disable iff (!rst_n || soft_rst_pulse)
        (track_iq_q && m_axis_iq_tvalid && m_axis_iq_tready && m_axis_iq_tlast)
        |-> ((obs_beats_q + 16'd1) == exp_beats_q)
    ) else $error("[NR_PHY_SVA] IQ slot beat count mismatch on TLAST: got=%0d exp=%0d",
                  obs_beats_q + 16'd1, exp_beats_q);

    a_phy_tuser_slot_start: assert property (
        @(posedge clk) disable iff (!rst_n || soft_rst_pulse)
        (track_iq_q && m_axis_iq_tvalid && m_axis_iq_tready)
        |-> (m_axis_iq_tuser[7] == (obs_beats_q == 16'd0))
    ) else $error("[NR_PHY_SVA] TUSER[7] slot_start mismatch at beat %0d", obs_beats_q);

endmodule
