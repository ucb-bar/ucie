// Test adapter_starved_mailbox_test on the design with registers, with the
// writes of software before the trigger
class register_starved_mailbox_test extends adapter_starved_mailbox_test;
  localparam int unsigned CLOCKS_TO_TRIGGER = 17;

  `uvm_component_utils(register_starved_mailbox_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_starved_mailbox_sequence stimulus;
    if (!$cast(stimulus, super.create_sequence()))
      `uvm_fatal("cast", "expected the sequence without credits")
    stimulus.clocks_to_trigger = CLOCKS_TO_TRIGGER;
    return stimulus;
  endfunction
endclass
