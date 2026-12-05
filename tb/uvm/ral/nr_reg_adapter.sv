// ============================================================================
// File: tb/uvm/ral/nr_reg_adapter.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM RAL bus adapter translating uvm_reg_bus_op to/from
//              axi4l_seq_item with WSTRB and SLVERR status mapping.
// ============================================================================
class nr_reg_adapter extends uvm_reg_adapter;
    `uvm_object_utils(nr_reg_adapter)

    function new(string name = "nr_reg_adapter");
        super.new(name);
        supports_byte_enable = 1;
        provides_responses   = 0;
    endfunction

    virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
        axi4l_seq_item tr = axi4l_seq_item::type_id::create("tr");
        tr.is_write       = (rw.kind == UVM_WRITE);
        tr.addr           = rw.addr[7:0];
        tr.data           = rw.data[31:0];
        tr.wstrb          = (rw.byte_en == 4'h0) ? 4'hF : rw.byte_en;
        tr.skew_aw_w      = 1'b0;
        tr.w_delay_cycles = 0;
        return tr;
    endfunction

    virtual function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
        axi4l_seq_item tr;
        if (!$cast(tr, bus_item)) begin
            `uvm_fatal("ADAPT", "bus_item is not of type axi4l_seq_item")
        end
        rw.kind   = tr.is_write ? UVM_WRITE : UVM_READ;
        rw.addr   = tr.addr;
        rw.data   = tr.data;
        rw.status = (tr.resp == 2'b00) ? UVM_IS_OK : UVM_NOT_OK;
    endfunction
endclass
