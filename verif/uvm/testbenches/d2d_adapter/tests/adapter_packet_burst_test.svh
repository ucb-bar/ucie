// Several packets arrive at once that the Adapter has to refuse
class adapter_packet_burst_test extends adapter_undefined_sender_test;
  `uvm_component_utils(adapter_packet_burst_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_packet_burst_sequence::type_id::create("stimulus");
  endfunction
endclass
