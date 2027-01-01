// Converts register model accesses to TileLink requests of a whole word
class tl_reg_adapter extends uvm_reg_adapter;
  `uvm_object_utils(tl_reg_adapter)

  function new(string name = "");
    super.new(name);
    supports_byte_enable = 0;
    provides_responses   = 1;
  endfunction

  virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
    tl_seq_item item = tl_seq_item::type_id::create("item");
    item.opcode  = (rw.kind == UVM_WRITE) ? TlAOpcodePutFull : TlAOpcodeGet;
    item.address = rw.addr;
    item.size    = TL_WORD_SIZE;
    item.mask    = '1;
    item.data    = rw.data;
    item.gap     = 0;
    return item;
  endfunction

  virtual function void bus2reg(
    uvm_sequence_item bus_item, ref uvm_reg_bus_op rw
  );
    tl_seq_item item;
    if (!$cast(item, bus_item)) `uvm_fatal("reg_adapt", "not a tl_seq_item")
    rw.kind    = item.is_write() ? UVM_WRITE : UVM_READ;
    rw.addr    = item.address;
    rw.data    = item.is_write() ? item.data : item.rsp_data;
    rw.byte_en = item.mask;
    rw.status  = (item.denied === 1'b0) ? UVM_IS_OK : UVM_NOT_OK;
  endfunction
endclass
