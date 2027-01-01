// Remote's side of the sideband. Messages of the states are sent in the
// order in which the states issued them, and received messages wait until a
// state consumes them
class remote_message_port extends sideband_base_sequence;
  typedef sideband_msg_e message_set_t[$];

  // Number of consecutive clock patterns up to the latest one, for the start of
  // the sideband
  int unsigned patterns_seen;

  remote_choices choices;
  message_spoiler spoiler;
  remote_power power;

  // Minimum residency of the design in a state before its timeout
  realtime residency_limit;

  // Header with an injected fault gets an undefined opcode and keeps its
  // parity
  bit spoils_opcodes;
  int unsigned unknown_opcodes[bit [4:0]];

  event arrived;

  // Sent once in the next SBINIT, before the {SBINIT done req} or between it
  // and the {SBINIT done resp}
  local sideband_packet early_packet;
  local bit is_early_after_request;
  local event message_sent_event;
  bit has_sent_early;
  realtime early_sent_at;

  localparam bit [2:0] PARTNER_PHY = 3'b100 | SidebandLayerPhy;

  local mailbox #(sideband_packet) outgoing;
  local sideband_packet waiting[$];

  // Remote's current state, and for the latest messages of each kind the
  // state in which the remote issued them. The transmission may start later
  training_state_e state = StateReset;
  typedef struct {
    training_state_e state;
    realtime         message_send_time;
  } origin_s;
  localparam int unsigned ORIGINS_KEPT = 4;
  local origin_s origins[sideband_msg_e][$];

  // Packets whose transmission isn't complete
  local int unsigned pending_packets[sideband_msg_e];

  int unsigned messages_dropped;

  local int unsigned packets_queued;
  local int unsigned packets_sent;

  `uvm_object_utils(remote_message_port)

  function new(string name = "");
    super.new(name);
    outgoing = new();
    spoiler = message_spoiler::type_id::create("spoiler");
  endfunction

  virtual task body();
    fork
      send_queued();
      collect_received();
    join
  endtask

  local task send_queued();
    forever begin
      sideband_packet packet;
      outgoing.get(packet);
      if (packet != null) begin
        send_packet(packet);
        pending_packets[packet.message]--;
      end
      packets_sent++;
    end
  endtask

  local function void note_origin(sideband_msg_e message);
    origin_s origin = '{state, $realtime};
    origins[message].push_back(origin);
    if (origins[message].size() > ORIGINS_KEPT)
      void'(origins[message].pop_front());
    pending_packets[message]++;
    -> message_sent_event;
  endfunction

  // Whether the remote issued this message, whose transmission started at that
  // time, in that state
  function bit state_when_sent(sideband_msg_e message, realtime began_at,
                           training_state_e state);
    if (!origins.exists(message)) return 0;
    for (int i = origins[message].size() - 1; i >= 0; i--)
      if (origins[message][i].message_send_time <= began_at)
        return origins[message][i].state == state;
    return 0;
  endfunction

  function bit is_open(sideband_msg_e message);
    return pending_packets.exists(message) && pending_packets[message] > 0;
  endfunction

  function bit has_pending_packets();
    return packets_sent != packets_queued;
  endfunction

  // After a timeout the remote may drop messages of that state that aren't sent
  // yet. The packets keep their positions, because others wait for their number
  function void forget_queued_messages();
    sideband_packet packets[$];
    sideband_packet packet;
    while (outgoing.try_get(packet)) packets.push_back(packet);
    foreach (packets[i]) begin
      if (is_of_training(packets[i])) begin
        pending_packets[packets[i].message]--;
        messages_dropped++;
        packets[i] = null;
      end
      void'(outgoing.try_put(packets[i]));
    end
  endfunction

  local function bit is_of_training(sideband_packet packet);
    if (packet == null || packet.is_clock_pattern ||
        packet.message == SidebandMsgTrainErrorEntryReq) return 0;
    return packet.message == SidebandMsgSbInitOutOfReset ||
           sideband_message_table::get().is_training_request(packet.message);
  endfunction

  local task collect_received();
    sideband_message_table messages = sideband_message_table::get();
    forever begin
      sideband_packet packet;
      heard.get(packet);
      if (packet.direction != SidebandDirectionToRemote) continue;
      patterns_seen = packet.is_clock_pattern ? patterns_seen + 1 : 0;
      if (messages.is_known(packet.message) &&
          messages.describe(packet.message).code[7] &&
          !(packet.message inside {SidebandMsgVendorDefined,
                                   SidebandMsgVendorDefinedWithData}))
        waiting.push_back(packet);
      -> arrived;
    end
  endtask

  // Returns once the packet has been sent. The packet of an interrupted state
  // is still sent
  local task queue_packet(sideband_packet packet);
    int unsigned number = ++packets_queued;
    if (carries_data(packet.opcode)) begin
      // Driver adds these to the minimum gap before and after the header
      packet.header_gap = choices.draw_header_gap() -
                          remote_choices::HEADER_GAP_LEAST;
      packet.data_gap = choices.draw_data_gap() -
                        remote_choices::HEADER_GAP_LEAST;
    end
    note_origin(packet.message);
    void'(outgoing.try_put(packet));
    wait (packets_sent >= number);
  endtask

  task send(sideband_msg_e message, bit [15:0] message_info = 0,
            bit [63:0] data = 0);
    sideband_packet packet = make_message(message, message_info, data);
    if (waits_for_software(message)) wait (!choices.is_paused);
    if (message == choices.misrouted_message && message != SidebandMsgUndefined)
      misroute(packet, .is_only_for_phy(1));
    if (spoiler.strikes(message)) begin
      `uvm_info("remote_error_injection", $sformatf("%s, %s", message.name(),
                                           spoiler.fault.name()), UVM_LOW)
      send_spoiled(packet);
    end else begin
      `uvm_info("remote_sends", message.name(), UVM_HIGH)
      queue_packet(packet);
    end
  endtask

  // First request after each of the two points where a training may pause
  local function bit waits_for_software(sideband_msg_e message);
    if (!choices.pauses_in_training) return message == SidebandMsgMbInitCalDoneReq;
    return message inside {SidebandMsgMbTrainValVrefEndReq,
                           SidebandMsgStartRxInitDToCPointTestReq,
                           SidebandMsgStartRxInitDToCEyeSweepReq};
  endfunction

  // Either the source or the destination is undefined. In SBINIT the only valid
  // destination is the PHY, and later a packet can be for the Adapter as well
  local function void misroute(sideband_packet packet, bit is_only_for_phy);
    bit [2:0] source = SidebandLayerPhy;
    bit [2:0] destination = PARTNER_PHY;
    spoiler.note_undefined_message();
    if ($urandom_range(1))
      do source = $urandom; while (source inside {[1:3]});
    else
      do destination = $urandom;
      while (destination == PARTNER_PHY || destination[2] && !is_only_for_phy);
    packet.location = SidebandLocationLink;
    packet.set_fixed_route(source, destination);
  endfunction

  local task send_spoiled(sideband_packet packet);
    spoiler.note_undefined_message();
    case (spoiler.fault)
      MessageFaultNeverSent: wait (0);

      // Channel lost the message, and the remote continues as if it had
      // arrived
      MessageFaultLost: ;
      MessageFaultSentAfterState: spoiler.straggler = packet;
      MessageFaultDelayed: begin
        spoiler.hold_back(residency_limit);
        queue_packet(packet);
      end
      MessageFaultRepeated: begin
        queue_packet(packet);
        queue_packet(copy_of(packet));
      end
      MessageFaultOutOfOrder: begin
        sideband_packet first = make_unexpected_message();
        spoiler.is_sent_twice = first.message == packet.message &&
                                first.message_info == packet.message_info &&
                                first.data == packet.data;
        spoiler.sent_twice += 32'(spoiler.is_sent_twice);
        queue_packet(first);
        queue_packet(packet);
      end
      MessageFaultReservedBitsSet: begin
        set_reserved_bits(packet);
        queue_packet(packet);
      end
      MessageFaultParityError: begin
        if (spoils_opcodes) spoil_opcode(packet);
        else packet.error = $urandom_range(1) ? SidebandErrorBadControlParity
                                              : SidebandErrorBadDataParity;
        queue_packet(packet);
      end
      MessageFaultPacketInData: send_packet_in_data();
      MessageFaultPowerLoss: cut_power_within(packet);

      // Remote continues as if the design had accepted the message
      MessageFaultUndefinedValue: begin
        undefine(packet, spoiler.is_x8);
        spoiler.struck_info = packet.message_info;
        queue_packet(packet);
      end
      MessageFaultTrainingEnded: begin
        -> spoiler.abandons_training;
        wait (0);
      end
    endcase
  endtask

  // Power loss occurs in the next message on the wires, which may be one of
  // the other role
  local task cut_power_within(sideband_packet packet);
    fork
      queue_packet(packet);
      power.cut_within(carries_data(packet.opcode));
    join_any
    wait (0);
  endtask

  function void plan_early_message(sideband_msg_e message,
                                   bit is_after_request);
    early_packet = make_message(message);
    is_early_after_request = is_after_request;
    has_sent_early = 0;
  endfunction

  // Read as a separate message, the header of a write has wrong data parity if
  // its data has an odd number of ones. Otherwise the data is read as the next
  // message, which has an undefined destination here
  typedef enum int {EarlyWriteDataAny, EarlyWriteDataHeaderAppearsInvalid,
      EarlyWriteDataDataAppearsInvalid,
                EarlyWriteDataIsDoneReq, EarlyWriteDataIsDoneResp} early_write_data_e;
  localparam bit [63:0] MESSAGE_FOR_NOBODY = 64'h12;

  task plan_early_access(bit is_write, bit is_after_request,
                         output bit [4:0] tag,
                         input early_write_data_e look = EarlyWriteDataAny,
                         input bit [63:0] flips = 0);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {
          location == SidebandLocationLink;
          is_write -> opcode == SidebandOpcodeMemoryWrite64;
          !is_write -> opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryRead64};
          address[23:20] == 0;})
      `uvm_fatal("randomize_failed", "register access")
    p_sequencer.reserve_access(packet.tag);
    packet.poison = 0;
    if (look == EarlyWriteDataHeaderAppearsInvalid) packet.data[0] ^= ~^packet.data;
    if (look == EarlyWriteDataDataAppearsInvalid) packet.data = MESSAGE_FOR_NOBODY;
    if (look == EarlyWriteDataIsDoneReq)
      packet.data = make_message(SidebandMsgSbInitDoneReq).pack_header();
    if (look == EarlyWriteDataIsDoneResp)
      packet.data = make_message(SidebandMsgSbInitDoneResp).pack_header();
    packet.data ^= flips;
    packet.set_route();
    tag = packet.tag;
    early_packet = packet;
    is_early_after_request = is_after_request;
    has_sent_early = 0;
  endtask

  task send_early(bit is_after_request);
    sideband_packet packet = early_packet;
    if (packet == null || is_after_request != is_early_after_request) return;
    early_packet = null;
    if (is_after_request) while (!is_open(SidebandMsgSbInitDoneReq)) @(message_sent_event);
    queue_packet(packet);
    early_sent_at = $realtime;
    has_sent_early = 1;
  endtask

  // Remote's Adapter writes a register of the design. No thread waits for
  // the completion. The data may equal the words of the sideband's own pattern
  task write_register(bit removes_power = 0, bit writes_pattern = 0);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {
          location == SidebandLocationLink;
          opcode inside {SidebandOpcodeMemoryWrite32, SidebandOpcodeMemoryWrite64};
          address[23:20] == 0;
          writes_pattern -> opcode == SidebandOpcodeMemoryWrite64 && byte_enable == '1;})
      `uvm_fatal("randomize_failed", "register write")
    p_sequencer.reserve_access(packet.tag);
    packet.poison = 0;
    if (writes_pattern) packet.data = CLOCK_PATTERN;
    packet.set_route();
    fork
      queue_packet(packet);
      if (removes_power) power.cut_within(.has_data(1));
    join
  endtask

  // Header of a register write arrives with wrong parity, and its data
  // looks like a separate packet. The design can't determine the end of that
  // header, but no part of it may reach a register or the Adapter
  task send_packet_in_data();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    sideband_packet hidden = sideband_packet::type_id::create("hidden");
    if (!packet.randomize() with {
          location == SidebandLocationLink;
          opcode == SidebandOpcodeMemoryWrite64;})
      `uvm_fatal("randomize_failed", "register write")
    if (!hidden.randomize() with {
          location == SidebandLocationLink;
          opcode inside {SidebandOpcodeMemoryWrite32, SidebandOpcodeMemoryWrite64,
                         SidebandOpcodeMemoryRead32,
                         SidebandOpcodeCompletionWithoutData, SidebandOpcodeMessageWithoutData};
          opcode == SidebandOpcodeMessageWithoutData ->
              message inside {sideband_packet::plain_adapter_messages};})
      `uvm_fatal("randomize_failed", "packet in data")
    packet.poison = 0;
    spoiler.note_undefined_message();
    packet.data = hidden.pack_header();
    packet.error = SidebandErrorBadControlParity;
    `uvm_info("packet_like_data", hidden.convert2string(), UVM_LOW)
    queue_packet(packet);
  endtask

  // Message without data that has one bit error
  task send_flawed_message(sideband_msg_e message, header_fault_e flaw,
                           bit is_only_for_phy = 0);
    sideband_packet packet = make_message(message);
    if (flaw == HeaderFaultRoute) begin
      misroute(packet, is_only_for_phy);
      spoiler.note_undefined_message(message, packet);
      queue_packet(packet);
      return;
    end
    spoiler.note_undefined_message(message, packet);
    if (flaw == HeaderFaultInfoBit)
      packet.message_info ^=
          16'(1 << $urandom_range($bits(packet.message_info) - 1));

    // Inverts the correct parity bit
    packet.error = flaw == HeaderFaultDataParity ? SidebandErrorBadDataParity :
                                               SidebandErrorBadControlParity;
    queue_packet(packet);
  endtask

  // Message with wrong control parity or, if a test selects it, with an
  // undefined opcode
  task send_corrupted_message(sideband_msg_e message);
    sideband_packet packet = make_message(message);
    spoiler.note_undefined_message(message, packet);
    if (spoils_opcodes) spoil_opcode(packet);
    else packet.error = SidebandErrorBadControlParity;
    queue_packet(packet);
  endtask

  // Parity stays correct, and one kind of these opcodes includes data
  local function void spoil_opcode(sideband_packet packet);
    bit [4:0] opcodes[$];
    for (int i = 0; i < 32; i++)
      if (!is_supported_opcode(5'(i)) && !is_dms_request(5'(i)))
        opcodes.push_back(5'(i));
    packet.error = SidebandErrorReservedOpcode;
    packet.unknown_opcode = opcodes[$urandom_range(opcodes.size() - 1)];
    unknown_opcodes[packet.unknown_opcode]++;
    packet.opcode = carries_data(packet.unknown_opcode) ?
        SidebandOpcodeMessageWithData : SidebandOpcodeMessageWithoutData;
    `uvm_info("unknown_opcode_summary", $sformatf("%05b in place of %s",
        packet.unknown_opcode, packet.message.name()), UVM_LOW)
  endfunction

  task send_undefined(sideband_msg_e message);
    sideband_packet packet = make_message(message);
    undefine(packet, spoiler.is_x8);
    spoiler.note_undefined_message(message, packet);
    queue_packet(packet);
  endtask

  // Error in the code of a message
  typedef enum int {MessageCodeFaultNone, MessageCodeFaultUnknownCode,
      MessageCodeFaultUnknownSubcode} message_code_fault_e;

  // Sent to the design's PHY at a time when no message is expected
  task send_unexpected_message(sideband_msg_e message, message_code_fault_e flaw =
      MessageCodeFaultNone);
    sideband_message_s entry = sideband_message_table::get().describe(message);
    sideband_packet packet = make_message(
        message, $urandom() & entry.info_mask,
        {$urandom(), $urandom()} & entry.data_mask);
    spoiler.note_undefined_message(message, packet);
    if (flaw != MessageCodeFaultNone) make_unknown(packet, flaw);
    packet.location = SidebandLocationLink;
    packet.set_fixed_route(SidebandLayerPhy, PARTNER_PHY);
    queue_packet(packet);
  endtask

  local function bit is_known_code(bit [7:0] code);
    sideband_message_table messages = sideband_message_table::get();
    sideband_msg_e message = message.first();
    repeat (message.num()) begin
      if (messages.is_known(message) &&
          messages.describe(message).code == code) return 1;
      message = message.next();
    end
    return 0;
  endfunction

  // Either no message has the code, or the code is valid and only the subcode
  // is undefined
  local function void make_unknown(sideband_packet packet, message_code_fault_e flaw);
    sideband_message_table messages = sideband_message_table::get();
    bit has_data = carries_data(packet.opcode);
    if (flaw == MessageCodeFaultUnknownCode)
      do packet.message_code = $urandom;
      while (is_known_code(packet.message_code));
    do packet.message_subcode = $urandom;
    while (messages.decode(has_data, packet.message_code,
                           packet.message_subcode) != SidebandMsgUndefined);
  endfunction

  local function sideband_packet make_unexpected_message();
    sideband_message_s entry =
        sideband_message_table::get().describe(spoiler.injected_message);
    return make_message(spoiler.injected_message, $urandom() & entry.info_mask,
                        {$urandom(), $urandom()} & entry.data_mask);
  endfunction

  local function sideband_packet copy_of(sideband_packet packet);
    return make_message(packet.message, packet.message_info, packet.data);
  endfunction

  // Any code except the one of a Stall, which is defined. Where the spec
  // requires zero, no other value is defined
  local function void set_reserved_bits(sideband_packet packet);
    sideband_message_s entry =
        sideband_message_table::get().describe(packet.message);
    bit [15:0] info_flaws = has_zero_info(packet.message) ? '0 :
                            16'($urandom()) & ~entry.info_mask;
    if ((packet.message_info | info_flaws) != MESSAGE_STALL)
      packet.message_info |= info_flaws;
    if (entry.has_data)
      packet.data |= {$urandom(), $urandom()} & ~entry.data_mask;
  endfunction

  // Message was in transmission when the training ended
  task send_late_message();
    if (spoiler.straggler == null) return;
    spoiler.note_undefined_message();
    queue_packet(spoiler.straggler);
    spoiler.straggler = null;
  endtask

  task send_pattern();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.is_clock_pattern = 1;
    queue_packet(packet);
  endtask

  // Takes the oldest packet with one of these messages and leaves the others
  // for their own consumers
  task await(message_set_t wanted, output sideband_packet packet);
    forever begin
      packet = take(wanted);
      if (packet != null) return;
      @(arrived);
    end
  endtask

  function sideband_packet take(message_set_t wanted);
    foreach (waiting[i])
      if (waiting[i].message inside {wanted}) begin
        sideband_packet packet = waiting[i];
        waiting.delete(i);
        return packet;
      end
    return null;
  endfunction

  function bit has_waiting(sideband_msg_e wanted);
    foreach (waiting[i]) if (waiting[i].message == wanted) return 1;
    return 0;
  endfunction

  function int unsigned count_waiting();
    return waiting.size();
  endfunction

  task wait_until_sent();
    wait (packets_sent == packets_queued);
  endtask

  // Both sides have left the states that the other messages belong to
  function void forget_all_but(message_set_t kept);
    sideband_packet remaining[$];
    foreach (waiting[i])
      if (waiting[i].message inside {kept}) remaining.push_back(waiting[i]);
    waiting = remaining;
  endfunction

  function void forget_messages();
    waiting.delete();
  endfunction

  // Messages of a training don't count in the next one
  function void forget_received();
    forget_messages();
    patterns_seen = 0;
  endfunction
endclass
