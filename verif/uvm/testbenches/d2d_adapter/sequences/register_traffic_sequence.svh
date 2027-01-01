// Software, the remote and the Protocol Layer write and read the registers at
// the same time. Every bit has been written with both values before
class register_traffic_sequence extends register_base_sequence;
  rand int unsigned accesses;
  constraint many_accesses_c { accesses inside {[100:200]}; }

  localparam int unsigned WRITE_PERCENT = 50;

  `uvm_object_utils(register_traffic_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    uvm_reg_bit_bash_seq bits = uvm_reg_bit_bash_seq::type_id::create("bits");
    bits.model = model;
    bits.start(null, this);
    settle();
    fork
      repeat (accesses) access_any();
      access_from_remote(accesses, 0);
      access_over(p_sequencer.software_sequencer, accesses, 0);
    join
    settle();
  endtask

  local task access_any();
    bit is_write = happens(WRITE_PERCENT);
    bit [register_bus_types_pkg::DATA_BITS-1:0] data = $urandom();
    link_register register = model.pick_register(is_write);
    access(is_write, register.get_address(), data,
           is_write ? BYTES'($urandom()) : '1);
  endtask
endclass
