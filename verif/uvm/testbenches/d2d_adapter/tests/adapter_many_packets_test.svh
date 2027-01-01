// Sends enough packets on the sideband for the pointers of every queue in the
// Adapter to wrap around
class adapter_many_packets_test extends adapter_undefined_sender_test;
  `uvm_component_utils(adapter_many_packets_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_many_packets_sequence::type_id::create("stimulus");
  endfunction
endclass
