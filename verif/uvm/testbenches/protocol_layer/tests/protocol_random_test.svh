// Random traffic with all behavior that both sides are allowed to have
class protocol_random_test extends protocol_base_test;
  `uvm_component_utils(protocol_random_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_random_sequence::type_id::create("stimulus");
  endfunction
endclass
