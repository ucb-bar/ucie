// Injects one fault into one message of the remote. The spoiler is idle until a
// test enables it, and it uses the number of messages per state from trainings
// without a fault
class message_spoiler extends uvm_object;
  // Fault, and the state and position of the message that receives it
  message_fault_e fault;
  training_state_e state;
  int unsigned place;

  // Message that receives the fault, if a test selects one
  sideband_msg_e target;
  local bit has_target;

  // Message to send before the affected one, for a fault that sends a message
  // out of order
  sideband_msg_e injected_message;

  // Both messages are identical bit for bit, so the message appeared twice on
  // the wire
  bit is_sent_twice;
  int unsigned sent_twice;

  // Design's request to end the training gets no response
  bit leaves_end_unanswered;

  // Delay of a delayed message, as a minimum percentage of the time limit of
  // the state
  int unsigned held_least = 50;
  int unsigned held_most = 80;

  bit has_struck;

  // Training that received the fault still runs, so the next message is
  // undefined. The testbench clears this once both sides have left the training
  bit disturbs_training;

  // Only for injected faults that require a training after a broken one, which
  // the checkers have to check again
  static bit is_after_interruption;

  // Last message of the remote was out of order and the design may still
  // report it. For an injected fault that reports it twice
  static bit is_after_unexpected_message;

  // The same for a remote in TRAINERROR whose {SBINIT done req} is still
  // pending
  static bit has_late_done;

  // The same for a remote in PHYRETRAIN
  static bit is_in_retrain;
  sideband_msg_e struck_message;
  realtime state_start;
  realtime struck_at;
  event struck;

  // Only for an injected fault. The checkers treat the run as one without a
  // broken message
  bit is_unreported;

  // Remote ends the training instead of sending the message
  event abandons_training;

  // Complete message, to be sent after the training has ended
  sideband_packet straggler;

  // Number of messages in each state, from trainings without a fault
  int unsigned messages_in[training_state_e];

  // Selects the valid width codes of this link
  bit is_x8;

  // MsgInfo of the message with an undefined value
  bit [15:0] struck_info;

  // Set from an intentionally undefined message to the next time that the
  // remote is in ACTIVE
  bit has_sent_undefined_message;

  // Kind of the last undefined message, if known
  sideband_msg_e undefined_kind = SidebandMsgUndefined;

  // All bits of the last undefined message, if the remote generated it
  sideband_packet undefined_packet;
  realtime undefined_message_start;

  // Time at which the last undefined message was recorded, which is when the
  // remote processes it
  realtime undefined_message_time;

  local bit is_armed;
  local training_state_e current;
  local int unsigned messages_sent;
  local realtime current_start;

  `uvm_object_utils(message_spoiler)

  function new(string name = "");
    super.new(name);
  endfunction

  function void note_undefined_message(sideband_msg_e message = SidebandMsgUndefined,
                         sideband_packet packet = null);
    if (!has_sent_undefined_message) undefined_message_start = $realtime;
    has_sent_undefined_message = 1;
    undefined_message_time = $realtime;
    undefined_kind = message;
    undefined_packet = packet;
  endfunction

  function void arm(message_fault_e fault, training_state_e state);
    this.fault = fault;
    this.state = state;
    place = $urandom_range(messages_in[state] - 1);
    has_struck = 0;
    is_sent_twice = 0;
    has_target = 0;
    straggler = null;
    is_armed = 1;
  endfunction

  // Selects the first message of this kind in the state
  function void aim(message_fault_e fault, training_state_e state,
                    sideband_msg_e target);
    arm(fault, state);
    this.target = target;
    has_target = 1;
  endfunction

  // Selects the last message of the state, so that no other message follows it
  function void arm_last(message_fault_e fault, training_state_e state);
    arm(fault, state);
    place = messages_in[state] - 1;
  endfunction

  // Records a fault in a message outside the training
  function void note_fault(message_fault_e fault, training_state_e state,
                           sideband_msg_e message = SidebandMsgUndefined);
    this.fault = fault;
    this.state = state;
    struck_message = message;
    has_struck = 1;
    is_sent_twice = 0;
    disturbs_training = 1;
    struck_at = $realtime;
    -> struck;
  endfunction

  function void disarm();
    is_armed = 0;
  endfunction

  // Fault shortens a state, so only states without a fault provide the count
  function void enter_state(training_state_e next);
    if (!is_armed && !has_struck && messages_sent > 0)
      messages_in[current] = messages_sent;
    current = next;
    current_start = $realtime;
    messages_sent = 0;
  endfunction

  // Called for each message that the remote is about to send. The first message
  // of SBINIT repeats until it is received, and the end of a training is not a
  // fault
  function bit strikes(sideband_msg_e message);
    bit hits;
    if (message inside {SidebandMsgSbInitOutOfReset, SidebandMsgTrainErrorEntryReq,
                        SidebandMsgTrainErrorEntryResp}) return 0;
    hits = is_armed && current == state &&
           (has_target ? message == target :
            fault == MessageFaultUndefinedValue ?
                messages_sent >= place && can_be_undefined(message) :
                messages_sent == place);
    messages_sent++;
    if (!hits) return 0;
    is_armed = 0;
    has_struck = 1;
    disturbs_training = 1;
    struck_message = message;
    state_start = current_start;
    struck_at = $realtime;
    -> struck;
    return 1;
  endfunction

  // Relative to the start of the state, because the design's time limit starts
  // there
  task hold_back(realtime residency_limit);
    realtime release_time = state_start +
                            $urandom_range(held_most, held_least) *
                            residency_limit / PERCENT;
    if (release_time > $realtime) #(release_time - $realtime);
  endtask

  function bit silences_end();
    return has_struck && leaves_end_unanswered;
  endfunction

  // Whether the design waits until its own time limit. An undefined width ends
  // the training immediately
  function bit withholds_credits_from_remote();
    return has_struck && (fault inside {MessageFaultNeverSent, MessageFaultLost,
                                        MessageFaultSentAfterState} ||
                          fault == MessageFaultUndefinedValue &&
                          !names_width(struck_message));
  endfunction

  // Whether the remote stops at the affected message. After a lost message it
  // may continue to messages that the design doesn't expect yet
  function bit stays_in_place();
    return fault == MessageFaultNeverSent;
  endfunction

  // Faults that the spec requires a die to tolerate
  function bit is_harmless();
    return fault inside {MessageFaultDelayed, MessageFaultReservedBitsSet};
  endfunction

  // Faults after which the progress of the training is undefined
  function bit has_open_outcome();
    return fault inside {MessageFaultRepeated, MessageFaultOutOfOrder};
  endfunction
endclass
