// Distinguishes an answer that was waiting for the bus as RDI went down from
// one that was decided after that. "There is no need to notify the remote Link
// partner" applies to a transition that begins with RDI down, and all Link
// Management requests "have an associated response", so the waiting answer may
// still leave
class waiting_answer_tracker extends uvm_object;
  localparam realtime NEVER = adapter_env_config::NEVER;

  // Set by the checker
  adapter_env_config cfg;
  adapter_link_state link;

  // Packets of the Adapter on RDI that follow each other without a gap
  local realtime bus_busy_since;
  local realtime bus_busy_until;

  // Open request for Disabled, and the stall of FDI that it needs
  local realtime asked_at;
  local realtime stalled_at;

  local realtime presence_ended_at;

  // State of FDI as RDI went down, and whether the request had been accepted by
  // then
  logic [3:0] state_before;
  local bit was_taken;

  local int unsigned late_answers;

  `uvm_object_utils(waiting_answer_tracker)

  function new(string name = "");
    super.new(name);
    restart();
  endfunction

  function void restart();
    bus_busy_since = NEVER;
    bus_busy_until = NEVER;
    asked_at = NEVER;
    stalled_at = NEVER;
    presence_ended_at = NEVER;
    was_taken = 0;
    late_answers = 0;
  endfunction

  // Called before the packet is judged
  function void note_packet(sideband_packet packet);
    if (packet.direction == SidebandDirectionFromRemote) begin
      if (!packet.is_stall() && asked_at == NEVER &&
          packet.message == SidebandMsgLinkMgmtAdapter0ReqDisable)
        asked_at = $realtime;
      return;
    end
    if (bus_busy_until == NEVER ||
        packet.start_time > bus_busy_until + 1.5 * cfg.clock_period)
      bus_busy_since = packet.start_time;
    bus_busy_until = $realtime;
  endfunction

  // Called after the packet is judged, as only the first late answer is allowed
  function void note_judged(sideband_packet packet);
    if (packet.direction != SidebandDirectionToRemote || packet.is_stall())
      return;
    if (is_late(packet.start_time) && is_link_answer(packet.message))
      late_answers++;
    if (packet.message == SidebandMsgLinkMgmtAdapter0RspDisable)
      asked_at = NEVER;
  endfunction

  function void note_rdi_down();
    state_before = link.fdi;
    was_taken = asked_at != NEVER &&
                $realtime - asked_at >= cfg.crossing_time() &&
                (!needs_stall(link.fdi, StatusDisabled) || stalled_at != NEVER);
    late_answers = 0;
  endfunction

  // Request without an answer ends with its link
  function void note_rdi_up();
    if (asked_at < link.link_since) asked_at = NEVER;
  endfunction

  function void note_presence(bit is_present);
    presence_ended_at = is_present ? NEVER : $realtime;
  endfunction

  function void note_fdi_event(layer_event item);
    if (item.kind == LayerEventStallAcknowledged) stalled_at = $realtime;
    if (item.kind == LayerEventStallFinished) stalled_at = NEVER;
  endfunction

  function bit is_late(realtime start);
    return is_link_down(link.rdi) && !link.has_new_link() &&
           start > link.went_down_at + cfg.crossing_time();
  endfunction

  function bit was_request_taken();
    return was_taken;
  endfunction

  function bit is_request_open();
    return asked_at != NEVER;
  endfunction

  function bit may_still_leave(realtime start);
    return was_taken && has_kept_bus(start);
  endfunction

  // Registered output can't react to an input in the clock in which the input
  // changes, so the presence is sampled one clock before the start
  function bit has_kept_bus(realtime start);
    bit was_present = presence_ended_at == NEVER ||
                      presence_ended_at > start - 0.5 * cfg.clock_period;
    return bus_busy_since != NEVER && bus_busy_since <= link.went_down_at &&
           start <= bus_busy_until + 1.5 * cfg.clock_period &&
           was_present && late_answers == 0;
  endfunction

  local function bit is_link_answer(sideband_msg_e message);
    return message inside {SidebandMsgLinkMgmtAdapter0RspActive,
                           SidebandMsgLinkMgmtAdapter0RspPmnak,
                           SidebandMsgLinkMgmtAdapter0RspL1,
                           SidebandMsgLinkMgmtAdapter0RspL2,
                           SidebandMsgLinkMgmtAdapter0RspLinkReset,
                           SidebandMsgLinkMgmtAdapter0RspDisable};
  endfunction
endclass
