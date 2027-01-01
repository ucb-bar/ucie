// Protocol Layer changes its request while the Adapter still owes the
// answer for Active
class adapter_shut_receiver_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_shut_receiver_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_shut_receiver_sequence::type_id::create("steps");
  endfunction
endclass
