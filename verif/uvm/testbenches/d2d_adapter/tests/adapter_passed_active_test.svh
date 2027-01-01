// The remote requests an exit just before it answers for Active
class adapter_passed_active_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_passed_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_passed_active_sequence::type_id::create("steps");
  endfunction
endclass
