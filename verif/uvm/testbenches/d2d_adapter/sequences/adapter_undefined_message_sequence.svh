// Complete messages with a good parity for the Adapter of the other die, for
// which it has no meaning. Some end the link, and the others have no effect
class adapter_undefined_message_sequence extends
    adapter_spoiled_packet_sequence;
  typedef enum int {MeaningUndefinedCode, MeaningUndefinedSubcode, MeaningWrongOpcode,
                    MeaningPhyMessage,
                MeaningVendorDefined, MeaningUnusedMessage, MeaningUndefinedInfo,
                MeaningNoCredit} meaning_e;

  // Set by the test, for messages that differ in MsgInfo only
  bit only_info;

  // Set by the test, for messages that the Adapter has no use for
  bit only_unused;

  // Each message is sent with such a value before any is repeated
  local bit was_sent[sideband_msg_e];

  // Those without a use alternate with the MsgInfo of a Stall
  local bit is_stall_turn;

  localparam int unsigned MESSAGES = 30;

  // Enough for both variants of all messages without a use
  localparam int unsigned UNUSED_MESSAGES = 40;
  localparam int unsigned STALL_PERCENT = 40;

  // Largest number of credits that a message returns, plus one
  localparam bit [15:0] TOO_MANY_CREDITS = 5;

  `uvm_object_utils(adapter_undefined_message_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function int unsigned rounds();
    return only_unused ? UNUSED_MESSAGES : MESSAGES;
  endfunction

  protected virtual function int unsigned link_down_percent();
    return 0;
  endfunction

  protected virtual function layer_sequencer pick_side();
    return p_sequencer.rdi_sequencer;
  endfunction

  protected virtual function sideband_packet make_packet(
      sideband_location_e bus);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    meaning_e meaning;
    if (!std::randomize(meaning) with {
          only_info == meaning inside {MeaningUndefinedInfo, MeaningNoCredit};
          only_unused -> meaning == MeaningUnusedMessage;
        }) `uvm_fatal("randomize", "kind of message")
    packet.location = bus;
    packet.set_message(pick_message(meaning));
    if (carries_data(packet.opcode)) packet.data = {$urandom, $urandom};
    if (meaning == MeaningVendorDefined) begin
      packet.message_info = $urandom;
      packet.message_subcode = $urandom;
    end
    change_encoding(packet, meaning);
    if (meaning == MeaningUndefinedInfo)
      packet.message_info = undefined_info(packet);
    else if (only_unused ? is_stall_turn
                         : meaning != MeaningNoCredit && happens(STALL_PERCENT))
      packet.message_info = '1;
    packet.set_fixed_route(SidebandLayerAdapter,
                           REMOTE_DESTINATION | SidebandLayerAdapter);
    `uvm_info("meaning", $sformatf(
                  "%s opcode 0b%0b code 0x%0h subcode 0x%0h info 0x%0h",
                  meaning.name(), packet.opcode, packet.message_code,
                  packet.message_subcode, packet.message_info), UVM_LOW)
    return packet;
  endfunction

  // Often one bit away from a value that is defined
  local function bit [15:0] undefined_info(sideband_packet packet);
    bit [15:0] info;
    do
      randcase
        1: info = $urandom;
        1: info = 1 << $urandom_range($bits(info) - 1);
        1: info = ~(1 << $urandom_range($bits(info) - 1));
        1: info = TOO_MANY_CREDITS;
      endcase
    while (sideband_message_table::get().is_defined_info(packet.message, info));
    return info;
  endfunction

  // One that fits, of the messages with an encoding of their own
  local function sideband_msg_e pick_message(meaning_e meaning);
    sideband_message_table messages = sideband_message_table::get();
    sideband_msg_e fitting[$];
    sideband_msg_e message = message.first();
    repeat (message.num()) begin
      if (messages.is_known(message) &&
          fits(message, messages.describe(message), meaning))
        fitting.push_back(message);
      message = message.next();
    end
    fitting.shuffle();
    if (meaning != MeaningUndefinedInfo && !only_unused) return fitting[0];
    if (was_sent.size() == fitting.size()) begin
      was_sent.delete();
      is_stall_turn = !is_stall_turn;
    end
    foreach (fitting[i])
      if (!was_sent.exists(fitting[i])) begin
        was_sent[fitting[i]] = 1;
        return fitting[i];
      end
    return fitting[0];
  endfunction

  local function bit fits(sideband_msg_e message, sideband_message_s entry,
                          meaning_e meaning);
    bit is_vendor_defined =
        entry.code == sideband_message_table::VENDOR_DEFINED_CODE;
    case (meaning)
      MeaningPhyMessage:     return entry.layer != SidebandLayerAdapter &&
                             !is_vendor_defined;
      MeaningVendorDefined: return is_vendor_defined;
      MeaningUnusedMessage: return entry.layer == SidebandLayerAdapter &&
                             (!entry.in_scope || message == SidebandMsgFinCapAdapter);
      MeaningUndefinedInfo: return entry.layer == SidebandLayerAdapter &&
                             (entry.may_stall || message == SidebandMsgNopCrd);
      MeaningNoCredit: return message == SidebandMsgNopCrd;
      default:         return entry.layer == SidebandLayerAdapter &&
                             !is_vendor_defined;
    endcase
  endfunction

  // Close to one that is defined, or random
  local function void change_encoding(sideband_packet packet,
                                      meaning_e meaning);
    sideband_message_table messages = sideband_message_table::get();
    if (!(meaning inside {MeaningUndefinedCode, MeaningUndefinedSubcode, MeaningWrongOpcode}))
      return;
    if (meaning == MeaningWrongOpcode)
      packet.opcode = carries_data(packet.opcode) ? SidebandOpcodeMessageWithoutData
                                                  : SidebandOpcodeMessageWithData;
    while (messages.decode(carries_data(packet.opcode), packet.message_code,
                           packet.message_subcode) != SidebandMsgUndefined) begin
      if (meaning == MeaningUndefinedCode) packet.message_code = $urandom;
      else packet.message_subcode = $urandom;
    end
  endfunction
endclass
