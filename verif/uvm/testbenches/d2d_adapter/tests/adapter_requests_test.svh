// Each neighbor of the Adapter requests every state, with no other traffic
class adapter_requests_test extends adapter_base_test;
  `uvm_component_utils(adapter_requests_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_requests_sequence::type_id::create("stimulus");
  endfunction
endclass
