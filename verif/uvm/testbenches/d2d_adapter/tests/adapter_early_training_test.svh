// FDI follows RDI down after the next training has begun, and the remote
// requests that state again on the new link
class adapter_early_training_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_early_training_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_early_training_sequence::type_id::create("steps");
  endfunction
endclass
