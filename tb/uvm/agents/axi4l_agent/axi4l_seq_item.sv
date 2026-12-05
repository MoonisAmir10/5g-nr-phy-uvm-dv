// ============================================================================
// File: tb/uvm/agents/axi4l_agent/axi4l_seq_item.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: AXI4-Lite transaction item supporting write/read, WSTRB,
//              response status (OKAY/SLVERR), and AW/W channel skewing.
// ============================================================================
class axi4l_seq_item extends uvm_sequence_item;
    rand bit        is_write;
    rand bit [7:0]  addr;
    rand bit [31:0] data;
    rand bit [3:0]  wstrb;
    bit [1:0]       resp;
    rand bit        skew_aw_w;
    rand bit        skew_w_before_aw;
    rand int        w_delay_cycles;
    rand int        bready_delay;
    rand int        rready_delay;

    constraint c_default {
        soft wstrb == 4'hF;
        soft skew_aw_w == 1'b0;
        soft skew_w_before_aw == 1'b0;
        w_delay_cycles inside {[0:3]};
        soft bready_delay == 0;
        soft rready_delay == 0;
        bready_delay inside {[0:2]};
        rready_delay inside {[0:2]};
        !(skew_aw_w && skew_w_before_aw);
    }

    `uvm_object_utils_begin(axi4l_seq_item)
        `uvm_field_int(is_write,         UVM_ALL_ON)
        `uvm_field_int(addr,             UVM_ALL_ON)
        `uvm_field_int(data,             UVM_ALL_ON)
        `uvm_field_int(wstrb,            UVM_ALL_ON)
        `uvm_field_int(resp,             UVM_ALL_ON)
        `uvm_field_int(skew_aw_w,        UVM_ALL_ON)
        `uvm_field_int(skew_w_before_aw, UVM_ALL_ON)
        `uvm_field_int(w_delay_cycles,   UVM_ALL_ON)
        `uvm_field_int(bready_delay,     UVM_ALL_ON)
        `uvm_field_int(rready_delay,     UVM_ALL_ON)
    `uvm_object_utils_end

    function new(string name = "axi4l_seq_item");
        super.new(name);
    endfunction

    function string convert2string();
        return $sformatf("%s addr=0x%02x data=0x%08x strb=0x%1x resp=%0d",
                         is_write ? "WR" : "RD", addr, data, wstrb, resp);
    endfunction
endclass
