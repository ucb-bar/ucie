// Sends one packet over the configuration bus, which is random unless set by
// the caller
class layer_packet_sequence extends layer_base_sequence;
  sideband_packet packet;
  bit is_from_old_link;
  int unsigned phases_in_reset;
  bit outlasts_training_start;

  `uvm_object_utils(layer_packet_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (packet == null) begin
      sideband_location_e bus = p_sequencer.cfg.config_location;
      bit asks = p_sequencer.cfg.role == LayerRoleUpper;
      packet = sideband_packet::type_id::create("packet");

      // On FDI only the Protocol Layer sends requests, and the Adapter only
      // responds
      if (!packet.randomize() with {
            location == bus;
            bus == SidebandLocationFdi ->
                asks != (opcode inside {SidebandOpcodeCompletionWithoutData,
                                        SidebandOpcodeCompletionWith32Data,
                                        SidebandOpcodeCompletionWith64Data});})
        `uvm_fatal("randomize", "packet")
    end
    send_packet(packet, is_from_old_link, phases_in_reset,
                outlasts_training_start);
  endtask
endclass
