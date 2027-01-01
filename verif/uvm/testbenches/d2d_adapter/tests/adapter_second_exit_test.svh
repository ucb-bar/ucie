// The remote requests LinkReset or Disabled with RDI down, and FDI hasn't been
// in that state since RDI went down
class adapter_second_exit_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_second_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_second_exit_sequence::type_id::create("steps");
  endfunction
endclass
