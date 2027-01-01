// Reports every error that an Adapter can report, and checks the reports of the
// block to software
class protocol_error_test extends protocol_base_test;
  `uvm_component_utils(protocol_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_error_sequence::type_id::create("stimulus");
  endfunction
endclass
