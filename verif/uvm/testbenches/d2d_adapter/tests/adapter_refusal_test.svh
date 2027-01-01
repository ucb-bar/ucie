// Remote sends requests that are always refused, close to a Retrain
class adapter_refusal_test extends adapter_base_test;
  `uvm_component_utils(adapter_refusal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_refusal_sequence::type_id::create("stimulus");
  endfunction
endclass
