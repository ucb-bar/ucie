// Requests with a header of all zeros arrive, and each has to be refused
class adapter_empty_header_test extends adapter_spoiled_packet_test;
  `uvm_component_utils(adapter_empty_header_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_broken_requests();
    return 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_empty_header_sequence::type_id::create("stimulus");
  endfunction
endclass
