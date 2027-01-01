// The remote requests Disabled as RDI enters LinkReset
class adapter_late_disable_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_late_disable_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_late_disable_sequence::type_id::create("steps");
  endfunction
endclass
