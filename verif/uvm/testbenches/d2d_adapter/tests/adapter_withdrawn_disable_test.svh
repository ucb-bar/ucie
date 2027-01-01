// Disabled is requested in LinkReset and withdrawn before it can be sent to the
// remote. FDI still has to pass through Disabled
class adapter_withdrawn_disable_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_withdrawn_disable_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_withdrawn_disable_sequence::type_id::create("steps");
  endfunction
endclass
