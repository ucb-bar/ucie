// Messages arrive from the remote that have no meaning for this Adapter
class adapter_undefined_message_test extends adapter_spoiled_packet_test;
  `uvm_component_utils(adapter_undefined_message_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_undefined_message_sequence::type_id::create("stimulus");
  endfunction
endclass
