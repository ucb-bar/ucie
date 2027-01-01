// Adapter enters Active.PMNAK without a previous request for power
// management. The block has to return to Active.
class protocol_refusal_test extends protocol_robustness_test;
  `uvm_component_utils(protocol_refusal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_refusal_sequence::type_id::create("stimulus");
  endfunction
endclass
