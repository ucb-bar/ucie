// Remote grants our exit as the time for its own Active request ends
class adapter_granted_exit_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_granted_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_granted_exit_sequence::type_id::create("steps");
  endfunction
endclass
