// Performs one access. The result is in the fields of the sequence afterwards.
class register_access_sequence extends uvm_sequence #(register_bus_item);
  bit                    is_write;
  bit [ADDRESS_BITS-1:0] address;
  bit [DATA_BITS-1:0]    data;
  bit [BYTES-1:0]        byte_enable = '1;
  bit                    is_doubled;
  bit                    is_denied;

  `uvm_object_utils(register_access_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    req = register_bus_item::type_id::create("req");
    start_item(req);
    req.is_write = is_write;
    req.address = address;
    req.data = data;
    req.byte_enable = byte_enable;
    req.is_doubled = is_doubled;
    finish_item(req);
    data = req.data;
    is_denied = req.is_denied;
  endtask
endclass
