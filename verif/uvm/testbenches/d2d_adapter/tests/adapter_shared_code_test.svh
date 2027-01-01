// Disabled is requested while an Active request is still open. Both use the
// same message code
class adapter_shared_code_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_shared_code_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_shared_code_sequence::type_id::create("steps");
  endfunction
endclass
