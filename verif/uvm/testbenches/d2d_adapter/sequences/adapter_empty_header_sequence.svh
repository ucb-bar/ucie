// Requests with a header of all zeros, on FDI and RDI. Even the destination is
// 0, which is undefined, so each request has to be refused
class adapter_empty_header_sequence extends adapter_spoiled_packet_sequence;
  localparam int unsigned PACKETS = 8;

  local bit is_on_fdi;

  `uvm_object_utils(adapter_empty_header_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function int unsigned rounds();
    return PACKETS;
  endfunction

  protected virtual function int unsigned link_down_percent();
    return 0;
  endfunction

  // No other requests here, as one of them could also use tag 0 while this one
  // is open
  protected virtual task use_registers();
  endtask

  protected virtual function layer_sequencer pick_side();
    is_on_fdi = !is_on_fdi;
    return is_on_fdi ? p_sequencer.fdi_sequencer : p_sequencer.rdi_sequencer;
  endfunction

  protected virtual function sideband_packet make_packet(
      sideband_location_e bus);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {
          location == bus;
          opcode == SidebandOpcodeMemoryRead32;
          tag == 0;
          byte_enable == 0;
          address == 0;
          poison == 0;
          credit_return == 0;})
      `uvm_fatal("randomize", "packet")
    packet.set_fixed_route(0, 0);
    return packet;
  endfunction
endclass
