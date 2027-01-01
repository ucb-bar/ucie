// Receiver stays open for longer than a timeout after the agreement
class adapter_slow_receiver_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_slow_receiver_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_slow_receiver_sequence::type_id::create("steps");
  endfunction
endclass
