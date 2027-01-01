// Packets with a good parity whose opcode is undefined for the Adapter, on FDI
// and RDI. Their length is that of another packet, so data may be present or
// missing
class adapter_unknown_packet_sequence extends adapter_spoiled_packet_sequence;
  localparam int unsigned PACKETS = 40;

  // Each of them is sent once before any is repeated
  local bit [4:0] still_to_come[$];

  `uvm_object_utils(adapter_unknown_packet_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function int unsigned rounds();
    return PACKETS;
  endfunction

  protected virtual function sideband_packet make_packet(
      sideband_location_e bus);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with { location == bus; })
      `uvm_fatal("randomize", "packet")
    packet.error = SidebandErrorReservedOpcode;
    packet.unknown_opcode = pick_opcode();

    // Data after this one would be treated as a header
    if (packet.unknown_opcode == SidebandOpcodeManagementWithoutData) spoil_data(packet);
    `uvm_info("unknown", $sformatf(
                  "opcode 0b%0b %s data on %s", packet.unknown_opcode,
                  carries_data(packet.opcode) ? "with" : "without",
                  bus.name()), UVM_LOW)
    return packet;
  endfunction

  local function bit [4:0] pick_opcode();
    if (still_to_come.size() == 0) begin
      still_to_come = '{SidebandOpcodeManagementWithoutData, SidebandOpcodeManagementWithData,
                        SidebandOpcodePriorityPacketMore, SidebandOpcodePriorityPacketLast};
      for (int unsigned opcode = 0; opcode < 1 << OPCODE_BITS; opcode++)
        if (!is_defined_opcode(opcode[OPCODE_BITS-1:0]))
          still_to_come.push_back(opcode[OPCODE_BITS-1:0]);
      still_to_come.shuffle();
    end
    return still_to_come.pop_front();
  endfunction
endclass
