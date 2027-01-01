// Dies agree on an exit between a stall of RDI and the state change that
// follows it
class adapter_old_stall_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_old_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_old_stall_sequence::type_id::create("steps");
  endfunction
endclass
