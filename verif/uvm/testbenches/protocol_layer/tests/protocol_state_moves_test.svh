// Every transition of the state machine, requested by either side and by both
class protocol_state_moves_test extends protocol_base_test;
  `uvm_component_utils(protocol_state_moves_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_whole_words();
    return 1;
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    protocol_state_moves_sequence stimulus =
        protocol_state_moves_sequence::type_id::create("stimulus");
    stimulus.makes_all = 1;
    return stimulus;
  endfunction
endclass
