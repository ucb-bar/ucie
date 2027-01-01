// Packets arrive of a kind that this design doesn't support
class adapter_unknown_packet_test extends adapter_spoiled_packet_test;
  `uvm_component_utils(adapter_unknown_packet_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_unknown_packet_sequence::type_id::create("stimulus");
  endfunction
endclass
