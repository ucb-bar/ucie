// Registers answer while the Adapter has no credit left on RDI
class adapter_unpaid_answer_test extends adapter_base_test;
  `uvm_component_utils(adapter_unpaid_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_unpaid_answer_sequence::type_id::create("stimulus");
  endfunction
endclass
