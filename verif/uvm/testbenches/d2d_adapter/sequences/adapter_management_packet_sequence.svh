// Single packet of management transport as the spec defines it, one word long
// or with data. The rules on credits then count exactly one credit for it
class adapter_management_packet_sequence extends
    adapter_spoiled_packet_sequence;

  // Set by the test
  bit has_data;
  bit is_on_rdi;

  `uvm_object_utils(adapter_management_packet_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    spoil_one(pick_side());
    #QUIET_TIME;
    settle();
  endtask

  protected virtual function layer_sequencer pick_side();
    return is_on_rdi ? p_sequencer.rdi_sequencer : p_sequencer.fdi_sequencer;
  endfunction

  protected virtual function sideband_packet make_packet(
      sideband_location_e bus);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {
          location == bus;
          opcode == (has_data ? SidebandOpcodeMemoryWrite64 : SidebandOpcodeMemoryRead64);
        }) `uvm_fatal("randomize", "packet")
    packet.error = SidebandErrorReservedOpcode;
    packet.unknown_opcode = has_data ? SidebandOpcodeManagementWithData
                                     : SidebandOpcodeManagementWithoutData;
    `uvm_info("management", $sformatf("opcode 0b%0b on %s",
                                      packet.unknown_opcode, bus.name()),
              UVM_LOW)
    return packet;
  endfunction
endclass
