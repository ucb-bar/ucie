// Test adapter_long_stall_test on the design with registers, without
// register accesses of other agents. Their random addresses would hit the
// registers of the mailbox
class register_long_stall_test extends adapter_long_stall_test;
  `uvm_component_utils(register_long_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_mailbox_sequence stimulus;
    if (!$cast(stimulus, super.create_sequence()))
      `uvm_fatal("cast", "expected the sequence of the mailbox")
    stimulus.remote_is_busy = 0;
    stimulus.remote_is_busy.rand_mode(0);
    stimulus.software_is_busy = 0;
    stimulus.software_is_busy.rand_mode(0);
    return stimulus;
  endfunction
endclass
