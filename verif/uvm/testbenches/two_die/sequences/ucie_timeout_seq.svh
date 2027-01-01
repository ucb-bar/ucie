// Changes one timeout of a die for its remote's messages, or restores the
// previous one. The PHY, its training states and the Adapter have separate
// timeouts.
class ucie_timeout_seq extends ucie_sw_seq;
  // Register field, and the word it is in
  string       field = "handshake_timeout_cycles";
  string       word  = "handshake_timeout_cycles";
  int unsigned cycles;
  int unsigned old_cycles;

  `uvm_object_utils(ucie_timeout_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  function void use_adapter();
    word  = "link_error_min_cycles";
    field = "adapter_timeout_cycles";
  endfunction

  function void use_training();
    word  = "train_edges_left";
    field = "train_timeout_cycles";
  endfunction

  task body();
    uvm_reg_data_t previous_value;
    read_field(word, field, previous_value);
    old_cycles = previous_value;
    write_field(word, field, cycles);
  endtask
endclass
