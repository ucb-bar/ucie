// Packet on FDI or RDI that the Adapter has to drop, with good ones around
// it. A wrong bit in the opcode often leads the receiver to a wrong length
class adapter_spoiled_packet_sequence extends adapter_base_sequence;
  typedef enum int {SpoilingWrongOpcodeBit, SpoilingWrongHeaderBit, SpoilingWrongDataParity,
                SpoilingUndefinedMessageDestination} spoiling_e;

  localparam int unsigned ROUNDS = 10;
  localparam int unsigned OPCODE_BITS = 5;

  // Without the parity bits themselves
  localparam int unsigned COVERED_BITS = HEADER_BITS - 2;

  // Percentage of rounds with FDI down and no link
  localparam int unsigned LINK_DOWN_PERCENT = 20;
  localparam int unsigned GOOD_PACKETS_MOST = 3;
  localparam int unsigned HEAD_START_MOST = 100;

  `uvm_object_utils(adapter_spoiled_packet_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (rounds()) begin
      settle();
      if (happens(link_down_percent())) spoil_without_link();
      else spoil_one(pick_side());
      #QUIET_TIME;
    end
    settle();
  endtask

  // Parity is checked there as well. In Reset the next link is about to
  // train
  local task spoil_without_link();
    state_status_e reached;
    randcase
      1: request_state(RequestDisabled, reached);
      1: request_state(RequestLinkReset, reached);
      2: begin
        take_link_down();
        wait (p_sequencer.rdi_sequencer.link.status == StatusReset);
        spoil_one(p_sequencer.fdi_sequencer);
        return;
      end
    endcase
    #QUIET_TIME;
    spoil_one(p_sequencer.fdi_sequencer);
  endtask

  protected virtual function int unsigned rounds();
    return ROUNDS;
  endfunction

  protected virtual function int unsigned link_down_percent();
    return LINK_DOWN_PERCENT;
  endfunction

  protected virtual function layer_sequencer pick_side();
    return $urandom_range(1) ? p_sequencer.fdi_sequencer : p_sequencer.rdi_sequencer;
  endfunction

  protected task spoil_one(layer_sequencer side);
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    carrier.packet = make_packet(side.cfg.config_location);
    fork
      begin
        use_registers();
        use_registers();
      end
      begin
        #($urandom_range(HEAD_START_MOST) * 1ns);
        carrier.start(side, this);
      end
    join
  endtask

  // Requests around it on FDI, which this die answers with and without a link
  protected virtual task use_registers();
    sideband_register_sequence traffic =
        sideband_register_sequence::type_id::create("traffic");
    if (!traffic.randomize() with {accesses inside {[1:GOOD_PACKETS_MOST]};})
      `uvm_fatal("randomize", "register accesses")
    traffic.only_reads = 1;
    traffic.start(p_sequencer.software_sequencer, this);
  endtask

  protected virtual function sideband_packet make_packet(
      sideband_location_e bus);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    spoiling_e spoiling;
    if (!std::randomize(spoiling) with {
          spoiling == SpoilingUndefinedMessageDestination -> bus == SidebandLocationRdi;
          spoiling dist {SpoilingWrongOpcodeBit := 3, SpoilingWrongHeaderBit := 1,
                         SpoilingWrongDataParity := 1,
                         SpoilingUndefinedMessageDestination := 2};})
      `uvm_fatal("randomize", "what is wrong with the packet")
    if (!packet.randomize() with {
          location == bus;
          bus == SidebandLocationFdi -> !(opcode inside {SidebandOpcodeCompletionWithoutData,
                                            SidebandOpcodeCompletionWith32Data,
                                            SidebandOpcodeCompletionWith64Data});
          spoiling == SpoilingUndefinedMessageDestination ->
              opcode inside {SidebandOpcodeMessageWithoutData, SidebandOpcodeMessageWithData};})
      `uvm_fatal("randomize", "packet")
    case (spoiling)
      SpoilingWrongOpcodeBit: begin
        packet.error = SidebandErrorFlippedHeaderBit;
        packet.flipped_bit = $urandom_range(OPCODE_BITS - 1);
      end
      SpoilingWrongHeaderBit: begin
        packet.error = SidebandErrorFlippedHeaderBit;
        packet.flipped_bit = $urandom_range(COVERED_BITS - 1);
      end
      SpoilingWrongDataParity: packet.error = SidebandErrorBadDataParity;
      default: packet.set_fixed_route(packet.source,
                                      $urandom_range(int'(REMOTE_DESTINATION)));
    endcase
    if (carries_data(packet.opcode) && !carries_data(packet.opcode_sent()))
      spoil_data(packet);
    `uvm_info("spoils", $sformatf("%s bit %0d of %s on %s", spoiling.name(),
                                  packet.flipped_bit, packet.convert2string(),
                                  bus.name()), UVM_LOW)
    return packet;
  endfunction

  // Receiver may treat it as a header, and the effect of a good header
  // there isn't defined
  protected function void spoil_data(sideband_packet packet);
    if (!sideband_packet::is_header_spoiled(packet.data)) packet.data[0] ^= 1;
  endfunction
endclass
