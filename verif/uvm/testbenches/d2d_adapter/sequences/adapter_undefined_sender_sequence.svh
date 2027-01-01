// Good messages and completions, except for a source that sends none. Over FDI
// the Protocol Layer sends either of them, though it may only send requests
class adapter_undefined_sender_sequence extends adapter_spoiled_packet_sequence;
  `uvm_object_utils(adapter_undefined_sender_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_packet(
      sideband_location_e bus);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    bit is_answer = sends_answer();
    if (!packet.randomize() with {
          location == SidebandLocationRdi;
          if (is_answer) {
            opcode inside {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                           SidebandOpcodeCompletionWith64Data};
            destination[2] == 1;
          } else opcode inside {SidebandOpcodeMessageWithoutData, SidebandOpcodeMessageWithData};})
      `uvm_fatal("randomize", "packet")

    // Good packet on FDI is never one of these
    packet.location = bus;
    if (bus == SidebandLocationFdi)
      packet.set_fixed_route(SidebandLayerProtocol, $urandom_range(1)
                                 ? SidebandLayerAdapter : SidebandLayerPhy);
    else
      packet.set_fixed_route(pick_source(is_answer), is_answer
          ? REMOTE_DESTINATION | SidebandLayerAdapter : packet.destination);
    `uvm_info("sender", $sformatf("0b%0b to 0b%0b on %s in %s", packet.source,
                                  packet.destination, bus.name(),
                                  packet.convert2string()), UVM_LOW)
    return packet;
  endfunction

  protected virtual function bit sends_answer();
    return $urandom_range(1);
  endfunction

  local function bit [2:0] pick_source(bit is_answer);
    bit [2:0] source;
    do source = $urandom();
    while (source inside {SidebandLayerAdapter, SidebandLayerPhy} ||
           source == SidebandLayerManagementGateway && !is_answer);
    return source;
  endfunction
endclass
