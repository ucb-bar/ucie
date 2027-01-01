// PHY may still deliver register requests of a link that went down. After a
// reset it has none, and none arrive once the next link trains. Messages may
// still arrive then
class late_request_sequence extends adapter_base_sequence;
  // Off where a write could change the behavior of the design
  bit may_write;

  // Messages of the remote's Adapter may be late as well
  bit with_messages;

  // Only this message is late, unless it is left undefined
  sideband_msg_e only_message = SidebandMsgUndefined;

  localparam int unsigned LATE_PERCENT = 50;
  localparam int unsigned REQUESTS_MOST = 8;
  localparam int unsigned GAP_MOST = 200;

  // Header alone takes two clocks on RDI, and with data it takes four
  localparam int unsigned HEADER_PHASES = 2;

  // Registers that every build has
  localparam bit [19:0] NEAR_OFFSETS = 20'h40;

  local layer_link_status link;

  `uvm_object_utils(late_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    link = p_sequencer.rdi_sequencer.link;
    if (with_messages)
      fork
        hand_over_in_trainings();
      join_none
    forever begin
      wait (link.is_present);
      link.wait_for_link_end();

      // Credits of the old link still count in Active
      wait (is_link_down(link.status) || link.in_reset);
      if (with_messages && $urandom_range(1)) hand_over_at_reset();

      // Late packets arrive in Reset, and some arrive earlier
      if ($urandom_range(1))
        wait (link.status === StatusReset || link.in_reset);
      if (happens(LATE_PERCENT)) hand_over_some();
      link.wait_for_reset_exit();
    end
  endtask

  local function bit has_link();
    return link.is_present || link.is_training;
  endfunction

  local function bit picks_message();
    return with_messages &&
           (only_message != SidebandMsgUndefined || $urandom_range(1));
  endfunction

  // It begins while the old link goes down and ends in Reset
  local task hand_over_at_reset();
    sideband_packet packet = picks_message() ? make_message()
                                             : make_request($urandom());
    int unsigned phases = carries_data(packet.opcode) ? 2 * HEADER_PHASES
                                                      : HEADER_PHASES;
    if (link.status !== StatusReset && !link.in_reset)
      hand_over(packet, $urandom_range(phases, 1));
  endtask

  // Until the next link is up or a reset occurs
  local task hand_over_in_trainings();
    sideband_packet packet;
    forever begin
      wait (link.is_present && !link.in_reset);
      wait (!link.is_present || link.in_reset);
      while (!link.is_present && !link.in_reset) begin
        wait (link.is_training || link.is_present || link.in_reset);
        if (happens(LATE_PERCENT)) begin
          #($urandom_range(GAP_MOST) * 1ns);
          packet = make_message();
          if (link.is_coming_up() && means_nothing_in_training(packet))
            hand_over(packet);
        end
        wait (!link.is_training || link.is_present || link.in_reset);
      end
    end
  endtask

  local task hand_over_some();
    bit [4:0] next_tag = $urandom();
    repeat ($urandom_range(REQUESTS_MOST, 1)) begin
      #($urandom_range(GAP_MOST) * 1ns);
      if (has_link() || link.in_reset) return;
      if (picks_message()) hand_over(make_message());
      else hand_over(make_request(next_tag));
      next_tag++;
    end
  endtask

  // Next link restarts tags and credits, so these packets use none of them
  local task hand_over(sideband_packet packet,
                       int unsigned phases_in_reset = 0);
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    carrier.packet = packet;
    carrier.phases_in_reset = phases_in_reset;

    // It comes from the remote and not from the PHY
    carrier.packet.destination = REMOTE_DESTINATION;
    carrier.packet.set_route();
    carrier.is_from_old_link = 1;
    carrier.outlasts_training_start = means_nothing_in_training(packet);
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  local function sideband_packet make_request(bit [4:0] free_tag);
    make_request = sideband_packet::type_id::create("request");
    if (!make_request.randomize() with {
          location == SidebandLocationRdi;
          opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryRead64,
                         SidebandOpcodeMemoryWrite32,
                         SidebandOpcodeMemoryWrite64, SidebandOpcodeConfigurationRead32,
                         SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite32,
                         SidebandOpcodeConfigurationWrite64};
          !may_write -> opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryRead64,
                                       SidebandOpcodeConfigurationRead32,
                                       SidebandOpcodeConfigurationRead64};
          address[19:0] < NEAR_OFFSETS;
          tag == free_tag;})
      `uvm_fatal("randomize", "late register request")
  endfunction

  // Remote may use registers while a link trains, and may request an exit.
  // An old packet of these kinds would be treated as a new one, and the other
  // kinds are only sent later
  local function bit means_nothing_in_training(sideband_packet packet);
    return is_message(packet.opcode) &&
           !(packet.message inside {SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                                    SidebandMsgLinkMgmtAdapter0ReqDisable});
  endfunction

  local function sideband_packet make_message();
    sideband_msg_e choices[] = '{
        SidebandMsgLinkMgmtAdapter0ReqActive, SidebandMsgLinkMgmtAdapter0ReqLinkReset,
        SidebandMsgLinkMgmtAdapter0ReqDisable, SidebandMsgLinkMgmtAdapter0ReqL1,
        SidebandMsgLinkMgmtAdapter0ReqL2, SidebandMsgAdvCapAdapter, SidebandMsgParityFeatureReq,
        SidebandMsgErrMsgCorrectable, SidebandMsgErrMsgNonFatal, SidebandMsgErrMsgFatal};
    sideband_msg_e message = choices[$urandom_range(choices.size() - 1)];
    if (only_message != SidebandMsgUndefined) message = only_message;
    make_message = sideband_packet::type_id::create("message");
    if (!make_message.randomize() with {opcode == SidebandOpcodeMessageWithoutData;})
      `uvm_fatal("randomize", "late message")
    make_message.set_message(
        message, 0, message == SidebandMsgAdvCapAdapter ? raw_streaming_capabilities()
                                              : 0);
    make_message.location = SidebandLocationRdi;
  endfunction
endclass
