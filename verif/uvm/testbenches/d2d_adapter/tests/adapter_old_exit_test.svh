// The remote requests an exit while FDI is still in the exit state of the last
// link
class adapter_old_exit_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_old_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_old_exit_sequence::type_id::create("steps");
  endfunction
endclass
