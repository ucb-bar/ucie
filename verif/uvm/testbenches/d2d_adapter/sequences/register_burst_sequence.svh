// Reads without a gap between them. The Adapter refuses some without the
// registers, as they are for a block that doesn't exist
class register_burst_sequence extends sideband_register_sequence;
  localparam int unsigned REQUESTS = 16;

  // Set by the sequence that starts this one
  int unsigned refused_percent = 50;

  `uvm_object_utils(register_burst_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // All of them have to wait at the driver, as it leaves no gap only between
  // waiting packets
  virtual task body();
    only_near_offsets = 1;
    only_first_block = 1;
    fork begin
      repeat (REQUESTS) begin
        bit [4:0] free_tag;
        sideband_packet packet;
        p_sequencer.reserve_access(free_tag);
        packet = make_request(free_tag);
        packet.location = p_sequencer.cfg.access_location;
        packet.set_route();
        fork
          send_packet(packet);
        join_none
      end
      wait fork;
    end join
  endtask

  // With one opcode there is no gap between them
  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = super.make_request(free_tag);
    packet.opcode = SidebandOpcodeMemoryRead32;
    packet.byte_enable[7:4] = 0;
    packet.address[1:0] = 0;
    if ($urandom_range(99) < refused_percent) packet.address[23:20] = '1;
    return packet;
  endfunction
endclass
