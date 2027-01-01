// Creates situations that random traffic rarely reaches, such as consecutive
// stalls or a LinkError during a stall
class protocol_corner_test extends protocol_base_test;
  `uvm_component_utils(protocol_corner_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_whole_words();
    return 1;
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_corner_sequence::type_id::create("stimulus");
  endfunction
endclass
