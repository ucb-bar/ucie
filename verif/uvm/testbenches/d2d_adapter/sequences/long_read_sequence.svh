// One read, whose completion takes longer than the request
class long_read_sequence extends register_burst_sequence;
  `uvm_object_utils(long_read_sequence)

  function new(string name = "");
    super.new(name);
    refused_percent = 0;
  endfunction

  virtual task body();
    int unsigned session = p_sequencer.link_session;
    bit [4:0] free_tag;
    sideband_packet packet;
    only_near_offsets = 1;
    only_first_block = 1;
    p_sequencer.reserve_access(free_tag);
    if (p_sequencer.link_session != session) return;
    packet = make_request(free_tag);
    packet.location = p_sequencer.cfg.access_location;
    packet.set_route();
    send_packet(packet);
  endtask

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = super.make_request(free_tag);
    packet.opcode = SidebandOpcodeMemoryRead64;
    packet.byte_enable = '1;
    packet.address[2:0] = 0;
    return packet;
  endfunction
endclass
