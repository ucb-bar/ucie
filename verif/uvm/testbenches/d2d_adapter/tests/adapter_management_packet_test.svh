// One packet of management transport ends the link and returns one credit
class adapter_management_packet_test extends adapter_spoiled_packet_test;
  localparam int unsigned KINDS = 4;

  `uvm_component_utils(adapter_management_packet_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_management_packet_sequence stimulus =
        adapter_management_packet_sequence::type_id::create("stimulus");
    {stimulus.has_data, stimulus.is_on_rdi} = $urandom_range(KINDS - 1);
    return stimulus;
  endfunction
endclass
