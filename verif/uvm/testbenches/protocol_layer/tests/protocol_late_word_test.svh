// Words still arrive in LinkError, where the receiver doesn't count as active.
// The test fails if no such word occurs.
class protocol_late_word_test extends protocol_robustness_test;
  `uvm_component_utils(protocol_late_word_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit sends_in_linkerror();
    return 1;
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_late_word_sequence::type_id::create("stimulus");
  endfunction
endclass
