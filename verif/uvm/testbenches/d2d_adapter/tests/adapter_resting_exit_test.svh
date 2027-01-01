// The remote requests Disabled on a link that this die hasn't used yet
class adapter_resting_exit_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_resting_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_resting_exit_sequence::type_id::create("steps");
  endfunction
endclass
