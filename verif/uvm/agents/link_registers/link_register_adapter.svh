// Converts register model operations into register bus items and back
class link_register_adapter extends uvm_reg_adapter;
  `uvm_object_utils(link_register_adapter)

  function new(string name = "");
    super.new(name);
    supports_byte_enable = 1;
    provides_responses = 0;
  endfunction

  virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
    register_bus_item item = register_bus_item::type_id::create("item");
    item.is_write = rw.kind == UVM_WRITE;
    item.address = rw.addr;
    item.data = rw.data;
    item.byte_enable = item.is_write ? rw.byte_en : '1;
    return item;
  endfunction

  virtual function void bus2reg(uvm_sequence_item bus_item,
                                ref uvm_reg_bus_op rw);
    register_bus_item item;
    if (!$cast(item, bus_item)) `uvm_fatal("cast", "not a register_bus_item")
    rw.kind = item.is_write ? UVM_WRITE : UVM_READ;
    rw.addr = item.address;
    rw.data = item.data;
    rw.byte_en = item.byte_enable;
    rw.status = item.is_denied ? UVM_NOT_OK : UVM_IS_OK;
  endfunction
endclass
