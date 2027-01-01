// One word in each direction and one stall
class protocol_thin_test extends protocol_base_test;
  `uvm_component_utils(protocol_thin_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_thin_sequence::type_id::create("stimulus");
  endfunction
endclass
