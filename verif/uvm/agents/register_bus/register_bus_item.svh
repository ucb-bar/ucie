// One access to one word, together with its response
class register_bus_item extends uvm_sequence_item;
  rand bit                    is_write;
  rand bit [ADDRESS_BITS-1:0] address;
  rand bit [DATA_BITS-1:0]    data;
  rand bit [BYTES-1:0]        byte_enable;

  // Repeats the same write in the next clock, before the response to the first
  // one
  bit is_doubled;

  logic is_denied;

  // Time at which the registers accepted the request
  realtime start_time;

  constraint word_aligned_c { address % BYTES == 0; }
  constraint whole_reads_c { !is_write -> byte_enable == '1; }

  `uvm_object_utils(register_bus_item)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function void do_copy(uvm_object rhs);
    register_bus_item other;
    super.do_copy(rhs);
    if (!$cast(other, rhs)) `uvm_fatal("copy", "not a register_bus_item")
    is_write = other.is_write;
    address = other.address;
    data = other.data;
    byte_enable = other.byte_enable;
    is_doubled = other.is_doubled;
    is_denied = other.is_denied;
    start_time = other.start_time;
  endfunction

  virtual function string convert2string();
    return $sformatf("%s 0x%h data 0x%h bytes 0b%b%s", is_write ? "write" : "read",
                     address, data, byte_enable, is_denied ? " denied" : "");
  endfunction
endclass
