// Every transition of the state machine with every request of the user
class protocol_wish_test extends protocol_base_test;
  `uvm_component_utils(protocol_wish_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_wish_sequence::type_id::create("stimulus");
  endfunction
endclass
