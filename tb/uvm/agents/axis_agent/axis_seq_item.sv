// ============================================================================
// File: tb/uvm/agents/axis_agent/axis_seq_item.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Packet-level AXI4-Stream transaction carrying 32-bit words,
//              TKEEP, TUSER sideband, and inter-beat bubble rate.
// ============================================================================
class axis_seq_item extends uvm_sequence_item;
    logic [31:0]      words[$];
    logic [3:0]       keeps[$];
    logic [7:0]       tusers[$];
    rand int unsigned idle_pct;

    constraint c_default {
        soft idle_pct inside {[0:15]};
    }

    `uvm_object_utils_begin(axis_seq_item)
        `uvm_field_queue_int(words,    UVM_ALL_ON)
        `uvm_field_queue_int(keeps,    UVM_ALL_ON)
        `uvm_field_queue_int(tusers,   UVM_ALL_ON)
        `uvm_field_int(idle_pct,       UVM_ALL_ON)
    `uvm_object_utils_end

    function new(string name = "axis_seq_item");
        super.new(name);
    endfunction

    function void pack_bytes(const ref byte unsigned bytes[$]);
        int n = bytes.size();
        int n_words = (n + 3) / 4;
        words.delete();
        keeps.delete();
        tusers.delete();
        for (int w = 0; w < n_words; w++) begin
            logic [31:0] d = 32'd0;
            logic [3:0]  k = 4'd0;
            for (int l = 0; l < 4; l++) begin
                int bi = w * 4 + l;
                if (bi < n) begin
                    d[l*8 +: 8] = bytes[bi];
                    k[l]        = 1'b1;
                end
            end
            words.push_back(d);
            keeps.push_back(k);
            tusers.push_back(8'd0);
        end
    endfunction

    function void unpack_bytes(ref byte unsigned bytes[$]);
        bytes.delete();
        foreach (words[i]) begin
            logic [3:0] k = (i < keeps.size()) ? keeps[i] : 4'hF;
            for (int l = 0; l < 4; l++) begin
                if (k[l]) begin
                    bytes.push_back(byte'(words[i][l*8 +: 8]));
                end
            end
        end
    endfunction

    function string convert2string();
        return $sformatf("AXIS pkt beats=%0d idle_pct=%0d", words.size(), idle_pct);
    endfunction
endclass
