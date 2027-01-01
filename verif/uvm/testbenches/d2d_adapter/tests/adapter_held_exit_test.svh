// The Protocol Layer requests LinkReset or Disabled while the Link trains, and
// holds the request until the Link is up
class adapter_held_exit_test extends adapter_base_test;
  `uvm_component_utils(adapter_held_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_held_exit_sequence::type_id::create("stimulus");
  endfunction
endclass
