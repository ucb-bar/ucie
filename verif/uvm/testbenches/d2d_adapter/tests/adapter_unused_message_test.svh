// Every message arrives that is defined, but belongs to a feature that the
// Adapter doesn't have
class adapter_unused_message_test extends adapter_spoiled_packet_test;
  `uvm_component_utils(adapter_unused_message_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_undefined_message_sequence stimulus =
        adapter_undefined_message_sequence::type_id::create("stimulus");
    stimulus.only_unused = 1;
    return stimulus;
  endfunction
endclass
