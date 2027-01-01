// Every request is sent twice, once for a layer that exists and once for one
// that doesn't, in either order. Only the destination distinguishes the two,
// and it never reaches the registers
class twin_request_sequence extends sideband_register_sequence;
  localparam int unsigned DESTINATION_MOST = 7;

  local sideband_packet first;

  `uvm_object_utils(twin_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet;

    // They may have no other error
    broken_percent = 0;
    only_near_offsets = 1;
    only_first_block = 1;
    if (first == null) begin
      packet = super.make_request(free_tag);
      packet.location = p_sequencer.cfg.access_location;
      packet.set_route();
      if ($urandom_range(1)) lose_destination(packet);
      first = packet;
      return packet;
    end
    if (!$cast(packet, first.clone())) `uvm_fatal("clone", "not a packet")
    packet.tag = free_tag;
    packet.keeps_route = 0;
    packet.set_route();
    if (!first.has_undefined_destination()) lose_destination(packet);
    first = null;
    return packet;
  endfunction

  local function void lose_destination(sideband_packet packet);
    do packet.set_fixed_route(packet.source,
                                 3'($urandom_range(DESTINATION_MOST)));
    while (!packet.has_undefined_destination());
  endfunction
endclass
