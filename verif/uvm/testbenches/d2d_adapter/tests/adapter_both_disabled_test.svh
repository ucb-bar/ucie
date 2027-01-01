// Our request for Disabled stays open while the one of the remote takes FDI to
// that state
class adapter_both_disabled_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_both_disabled_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_both_disabled_sequence::type_id::create("steps");
  endfunction
endclass
