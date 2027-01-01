// Adapter responds late and in any order, and every handshake still has to
// complete
class protocol_handshake_test extends protocol_base_test;
  `uvm_component_utils(protocol_handshake_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_whole_words();
    return 1;
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_handshake_sequence::type_id::create("stimulus");
  endfunction
endclass
