// Coverage of link bring-up, the causes of link down, and the combinations of
// FDI and RDI states
class adapter_link_coverage extends uvm_component implements adapter_watcher;
  typedef enum int {CauseProtocolLayer, CauseRemote, CauseRdi} cause_e;
  typedef enum int {ExchangeResultAgreed, ExchangeResultNoRawFormatHere,
                    ExchangeResultNoRawFormatThere, ExchangeResultNoStreaming,
                ExchangeResultRetimer} exchange_result_e;
  typedef enum int {MomentWithoutLink, MomentWhileTraining, MomentAfterTraining,
                MomentWhileRdiIsActive} moment_e;
  typedef enum int {TakenWhileRequested, TakenWithNop, TakenWithNextRequest, TakenNever} taken_e;

  // Clocks before the timeout in which a Stall is almost too late
  localparam int unsigned LAST_CLOCKS = 3;

  // Clocks before the timeout in which a Stall is late but in time
  localparam int unsigned EARLY_CLOCKS = 40;

  adapter_env_config cfg;
  adapter_link_state link;

  `uvm_component_utils(adapter_link_coverage)

  // State of the present bring-up
  local bit after_retrain;
  local adapter_capabilities_s heard;
  local bit was_heard;
  local bit was_sent;
  local bit has_raw_format;
  local bit heard_first;
  local bit was_present;
  local bit rdi_is_present;
  local bit asked_before_presence;
  local bit withdrew_before_presence;
  local bit remote_asked_first;
  local bit remote_answered_first;
  local bit active_requested;
  local bit active_answered;
  local cause_e exit_cause;
  local realtime waiting_since;
  local bit rdi_is_leaving;
  local realtime rdi_stall_ended;
  local logic [3:0] fdi_at_stall;
  local bit late_request_seen;
  local realtime late_request_at;
  local bit asked_for_linkreset;

  // RDI is in Active without a request of the Adapter, and the state of FDI at
  // that moment
  local bit is_unasked;
  local logic [3:0] fdi_at_passage;

  // Last words of the Protocol Layer, accepted before FDI has followed RDI down
  covergroup old_link_words with function sample(logic [3:0] rdi);
    option.per_instance = 1;
    option.comment = "RDI goes down first, or on to the next link";
    where_rdi_is: coverpoint rdi {
      bins states[] = {StatusReset, StatusActive, StatusLinkReset,
                       StatusDisabled, StatusLinkError};
    }
  endgroup

  covergroup state_pairs;
    option.per_instance = 1;
    option.comment = "state machine hierarchy";
    rdi: coverpoint link.rdi {
      bins states[] = {StatusReset, StatusActive, StatusRetrain,
                       StatusLinkReset, StatusDisabled, StatusLinkError};
    }
    fdi: coverpoint link.fdi {
      bins states[] = {StatusReset, StatusActive, StatusRetrain,
                       StatusLinkReset, StatusDisabled, StatusLinkError};
    }
    both: cross rdi, fdi {
      // The Adapter requests the next link only after FDI has left LinkError.
      // RDI also reaches Reset only after FDI has left Retrain
      ignore_bins rdi_left_early =
          binsof(rdi) intersect {StatusActive} &&
          binsof(fdi) intersect {StatusLinkError};
      ignore_bins old_retrain =
          binsof(rdi) intersect {StatusReset} &&
          binsof(fdi) intersect {StatusRetrain};
    }
  endgroup

  // RDI moves while FDI is still held in LinkError, and FDI shows the missed
  // state afterwards
  covergroup moves_behind_linkerror with function sample(logic [3:0] status,
                                                         bit is_on_fdi);
    option.per_instance = 1;
    option.comment = "RDI ahead of an FDI in LinkError";
    move: coverpoint {is_on_fdi, status} {
      bins fails_again = {{1'b0, StatusLinkError}};
      bins misses_linkreset = {{1'b0, StatusLinkReset}};
      bins misses_disabled = {{1'b0, StatusDisabled}};
      bins shows_linkreset = {{1'b1, StatusLinkReset}};
      bins shows_disabled = {{1'b1, StatusDisabled}};
    }
  endgroup

  covergroup exits with function sample(cause_e cause, logic [3:0] target,
                                        logic [3:0] from);
    option.per_instance = 1;
    option.comment = "the way down to LinkReset, Disabled and LinkError";
    causes: coverpoint cause;
    targets: coverpoint target {
      bins states[] = {StatusLinkReset, StatusDisabled};
    }
    sources: coverpoint from {
      bins states[] = {StatusReset, StatusActive, StatusRetrain,
                       StatusLinkReset};
    }
    reason: cross causes, targets, sources {
      // State has no transition to itself
      ignore_bins no_move = binsof(targets) intersect {StatusLinkReset} &&
                            binsof(sources) intersect {StatusLinkReset};
    }
  endgroup

  // The Protocol Layer requests an exit from a link that isn't up yet
  covergroup held_exits with function sample(logic [3:0] request,
                                             moment_e moment);
    option.per_instance = 1;
    option.comment = "a request while the link trains";
    requests: coverpoint request {
      bins each[] = {RequestLinkReset, RequestDisabled};
    }
    moments: coverpoint moment;
    both: cross requests, moments;
  endgroup

  // FDI goes down from a link that has already ended on RDI
  covergroup old_link_exits with function sample(
      logic [3:0] from, logic [3:0] target, bit is_training);
    option.per_instance = 1;
    option.comment = "an exit without a remote to agree";
    moves: coverpoint {from, target} {
      bins active_to_linkreset = {{StatusActive, StatusLinkReset}};
      bins active_to_disabled = {{StatusActive, StatusDisabled}};
      bins linkreset_to_disabled = {{StatusLinkReset, StatusDisabled}};
    }
    next_link_trains: coverpoint is_training;
    both: cross moves, next_link_trains;
  endgroup

  // Remote ends a link right after its training
  covergroup unasked_actives with function sample(logic [3:0] fdi,
                                                  logic [3:0] target);
    option.per_instance = 1;
    option.comment = "through Active without a request to the remote";
    fdi_is_active: coverpoint is_active(fdi);
    targets: coverpoint target {
      bins states[] = {StatusLinkReset, StatusDisabled};
    }
    both: cross fdi_is_active, targets;
  endgroup

  // Maximum speed of RDI changes in Reset, while FDI may be in another
  // state
  covergroup speed_limits with function sample(logic [3:0] fdi);
    option.per_instance = 1;
    option.comment = "pl_max_speedmode, where FDI is meanwhile";
    fdi_states: coverpoint fdi {
      bins states[] = {StatusReset, StatusLinkReset, StatusDisabled,
                       StatusLinkError};
    }
  endgroup

  // RDI enters LinkReset while it is requested, or as the request changes
  covergroup changed_exits with function sample(taken_e moment);
    option.per_instance = 1;
    option.comment = "LinkReset gives way to Disabled";
    moments: coverpoint moment;
  endgroup

  // Gap is 0 where the state changes inside the handshake
  covergroup rdi_stalls with function sample(int unsigned gap,
                                             logic [3:0] target,
                                             logic [3:0] fdi);
    option.per_instance = 1;
    option.comment = "how a stall ends as RDI leaves Active or stays";
    gaps: coverpoint gap {
      bins moves_first = {0};
      bins next_clock = {1};
      bins short_gap = {[2:20]};
      bins long_gap = {[21:100]};
      bins longest = {[101:$]};
    }
    targets: coverpoint target {
      bins states[] = {StatusRetrain, StatusLinkReset, StatusDisabled,
                       StatusActive};
    }
    fdi_is_active: coverpoint is_active(fdi);
    all_of_them: cross gaps, targets, fdi_is_active;
  endgroup

  covergroup late_requests with function sample(logic [3:0] status,
                                                sideband_opcode_e opcode);
    option.per_instance = 1;
    option.comment = "register requests that outlive their link";
    states: coverpoint status {
      bins down[] = {StatusReset, StatusLinkReset, StatusDisabled,
                     StatusLinkError};
    }
    accesses: coverpoint is_register_read(opcode);
  endgroup

  covergroup training_accesses with function sample(
      logic [3:0] status, sideband_opcode_e opcode);
    option.per_instance = 1;
    option.comment = "register requests while the link trains";
    states: coverpoint status {
      bins down[] = {StatusReset, StatusLinkReset, StatusDisabled};
    }
    accesses: coverpoint is_register_read(opcode);
    both: cross states, accesses;
  endgroup

  // Answer takes some time, so the last request is the critical one
  covergroup late_gaps with function sample(int unsigned nanoseconds);
    option.per_instance = 1;
    option.comment = "from the last old request to the new link";
    gaps: coverpoint nanoseconds {
      bins short_gaps = {[0:20]};
      bins medium_gaps = {[21:100]};
      bins long_gaps = {[101:$]};
    }
  endgroup

  // Each Stall restarts a wait, and the last clocks before the timeout are the
  // critical ones
  covergroup stalls with function sample(sideband_msg_e message,
                                         int signed clocks_left);
    option.per_instance = 1;
    option.comment = "the Stall form of a message resets the timeout";
    exchange: coverpoint message {
      bins capabilities[] = {SidebandMsgAdvCapAdapter, SidebandMsgFinCapAdapter,
                             SidebandMsgAdvCapCxl,
                             SidebandMsgFinCapCxl, SidebandMsgMultiProtAdvCapAdapter,
                             SidebandMsgMultiProtFinCapAdapter};
    }
    handshakes: coverpoint message {
      bins requests[] = {SidebandMsgLinkMgmtAdapter0ReqActive};
      bins answers[] = {SidebandMsgLinkMgmtAdapter0RspActive,
                        SidebandMsgLinkMgmtAdapter0RspLinkReset,
                        SidebandMsgLinkMgmtAdapter0RspDisable};
    }
    left: coverpoint clocks_left {
      bins last_clocks = {[0:LAST_CLOCKS]};
      bins few = {[LAST_CLOCKS + 1:20]};
      bins many = {[21:$]};
    }
    exchange_left: cross exchange, left;
    handshakes_left: cross handshakes, left;
  endgroup

  covergroup access_settings with function sample(logic [3:0] threshold);
    option.per_instance = 1;
    option.comment = "ERG-10, Remote Register Access Threshold";
    thresholds: coverpoint threshold {
      bins one = {1};
      bins few = {[2:3]};
      bins by_default = {4};
      bins many = {[5:15]};
    }
  endgroup

  covergroup bring_ups;
    option.per_instance = 1;
    option.comment = "who comes first in the bring-up";
    comes_from_retrain: coverpoint after_retrain;
    who_asks_first: coverpoint remote_asked_first;
    who_answers_first: coverpoint remote_answered_first;
    asks_early: coverpoint asked_before_presence;
    withdraws: coverpoint withdrew_before_presence;
    order: cross who_asks_first, who_answers_first;
  endgroup

  covergroup exchanges with function sample(exchange_result_e result,
                                            bit heard_first);
    option.per_instance = 1;
    option.comment = "what the two dies offer";
    results: coverpoint result;
    order: coverpoint heard_first;
  endgroup

  covergroup timeouts with function sample(logic [3:0] reason,
                                           logic [2:0] waited_for);
    option.per_instance = 1;
    option.comment = "Adapter Timeout encoding and response type";
    reasons: coverpoint reason {
      bins seen[] = {AdapterTimeoutExchange, AdapterTimeoutResponse, AdapterTimeoutActiveEntry};
    }
    answers: coverpoint waited_for iff (reason == AdapterTimeoutResponse) {
      bins seen[] = {AdapterWaitedForActive, AdapterWaitedForL1, AdapterWaitedForL2,
                     AdapterWaitedForLinkReset, AdapterWaitedForDisabled};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    old_link_words = new();
    state_pairs = new();
    moves_behind_linkerror = new();
    exits = new();
    bring_ups = new();
    exchanges = new();
    timeouts = new();
    held_exits = new();
    access_settings = new();
    late_requests = new();
    rdi_stalls = new();
    changed_exits = new();
    speed_limits = new();
    training_accesses = new();
    late_gaps = new();
    stalls = new();
    old_link_exits = new();
    unasked_actives = new();
  endfunction

  virtual function void restart();
    forget_link();
    was_present = 0;
    rdi_is_present = 0;
    late_request_seen = 0;
    rdi_is_leaving = 0;
    asked_for_linkreset = 0;
    is_unasked = 0;
    asked_before_presence = 0;
    withdrew_before_presence = 0;
    exit_cause = CauseRdi;
  endfunction

  local function void forget_link();
    was_heard = 0;
    was_sent = 0;
    forget_handshake();
  endfunction

  local function void forget_handshake();
    remote_asked_first = 0;
    remote_answered_first = 0;
    active_requested = 0;
    active_answered = 0;
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    state_pairs.sample();
    if (link.fdi == StatusLinkError && is_link_down(from))
      moves_behind_linkerror.sample(link.rdi, 0);
    note_stall_end();
    if (asked_for_linkreset) changed_exits.sample(moment_taken(item));
    asked_for_linkreset = 0;
    if (is_active(link.rdi) && !is_active(from)) waiting_since = $realtime;
    if (is_unasked) begin
      unasked_actives.sample(fdi_at_passage, link.rdi);
      if (!is_active(fdi_at_passage) && link.rdi == StatusLinkReset)
        situation_log::note("unrequested_link_ends_behind_fdi");
    end
    is_unasked = from == StatusReset && link.rdi == StatusActive &&
                 item.past.lp_state_req != RequestActive;
    fdi_at_passage = link.fdi;
    if (is_link_down(link.rdi)) forget_link();
    else if (!is_active(link.rdi)) forget_handshake();
  endfunction

  local function taken_e moment_taken(layer_event item);
    if (link.rdi != StatusLinkReset) return TakenNever;
    if (item.now.lp_state_req == RequestLinkReset) return TakenWhileRequested;
    return item.now.lp_state_req == RequestNop ? TakenWithNop : TakenWithNextRequest;
  endfunction

  // By this time RDI has changed state, or it stays in Active
  local function void note_stall_end();
    if (rdi_is_leaving)
      rdi_stalls.sample(rdi_stall_ended == 0 ? 0 :
                        ($realtime - rdi_stall_ended) / cfg.clock_period,
                        link.rdi, fdi_at_stall);
    rdi_is_leaving = 0;
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    state_pairs.sample();
    if (link.shows_missed_exit) moves_behind_linkerror.sample(link.fdi, 1);
    if (link.fdi inside {StatusLinkReset, StatusDisabled}) begin
      if (is_link_down(link.rdi) && link.rdi != StatusReset)
        exit_cause = CauseRdi;
      exits.sample(exit_cause, link.fdi, from);
      if (link.was_on_old_link)
        old_link_exits.sample(from, link.fdi, link.is_coming_up);
    end
    if (link.fdi == StatusActive && !is_active(from)) begin
      after_retrain = from == StatusRetrain;
      bring_ups.sample();
    end
    if (link.fdi != StatusReset) return;
    asked_before_presence = 0;
    withdrew_before_presence = 0;
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (item.kind == LayerEventStallAcknowledged && link.rdi == StatusActive) begin
      rdi_is_leaving = 1;
      rdi_stall_ended = 0;
      fdi_at_stall = link.fdi;
    end
    if (item.kind == LayerEventStallFinished) rdi_stall_ended = $realtime;
    if (item.kind == LayerEventLinkResumed) note_stall_end();
    if (link.has_link && late_request_seen) begin
      late_gaps.sample(($realtime - late_request_at) / 1ns);
      late_request_seen = 0;
    end
    if (item.kind == LayerEventSpeedLimitChanged) speed_limits.sample(link.fdi);
    if (item.kind == LayerEventPresenceChanged)
      rdi_is_present = item.now.pl_inband_pres;
    if (item.kind == LayerEventRequestChanged && link.rdi == StatusReset &&
        item.now.lp_state_req == RequestLinkReset) asked_for_linkreset = 1;
  endfunction

  virtual function void note_fdi_event(layer_event item);
    if (item.kind == LayerEventPresenceChanged) was_present = item.now.pl_inband_pres;
    if (item.kind != LayerEventRequestChanged) return;
    if (link.fdi_request inside {RequestLinkReset, RequestDisabled}) begin
      exit_cause = CauseProtocolLayer;
      if (link.fdi == StatusReset)
        held_exits.sample(link.fdi_request, present_moment());
    end
    if (link.fdi != StatusReset || was_present) return;
    if (link.fdi_request == RequestActive) asked_before_presence = 1;
    else if (asked_before_presence) withdrew_before_presence = 1;
  endfunction

  local function moment_e present_moment();
    if (is_active(link.rdi)) return MomentWhileRdiIsActive;
    if (!link.is_coming_up) return MomentWithoutLink;
    return rdi_is_present ? MomentAfterTraining : MomentWhileTraining;
  endfunction

  virtual function void note_message(sideband_packet packet);
    bit is_ours = packet.direction == SidebandDirectionToRemote;
    if (packet.is_stall()) begin
      if (!is_ours) note_stall(packet);
      return;
    end
    note_wait_start(packet);
    if (!is_ours && is_register_request(packet.opcode)) note_request(packet);
    case (packet.message)
      SidebandMsgAdvCapAdapter: note_capabilities(packet);
      SidebandMsgLinkMgmtAdapter0ReqActive: begin
        if (!active_requested) remote_asked_first = !is_ours;
        active_requested = 1;
      end
      SidebandMsgLinkMgmtAdapter0RspActive: begin
        if (!active_answered) remote_answered_first = !is_ours;
        active_answered = 1;
      end
      SidebandMsgLinkMgmtAdapter0ReqLinkReset, SidebandMsgLinkMgmtAdapter0ReqDisable:
        if (!is_ours) exit_cause = CauseRemote;
      default: ;
    endcase
  endfunction

  // Tracking one wait at a time is enough, as the remote omits one message
  local function void note_wait_start(sideband_packet packet);
    if (packet.direction == SidebandDirectionToRemote &&
        sideband_message_table::get().is_link_management_request(
            packet.message)) waiting_since = packet.start_time;
  endfunction

  local function void note_stall(sideband_packet packet);
    realtime timeout = cfg.handshake_timeout;
    int signed clocks_left;
    if (timeout != 0) begin
      clocks_left = (timeout - ($realtime - waiting_since)) / cfg.clock_period;
      stalls.sample(packet.message, clocks_left);
      if (clocks_left inside {[0:LAST_CLOCKS]})
        situation_log::note({"last_stall_", packet.message.name()});
      if (clocks_left inside {[LAST_CLOCKS + 1:EARLY_CLOCKS]})
        situation_log::note({"early_stall_", packet.message.name()});
    end
    waiting_since = $realtime;
  endfunction

  local function void note_request(sideband_packet packet);
    if (link.has_new_link())
      training_accesses.sample(link.rdi, packet.opcode);
    if (link.has_link || !is_link_down(link.rdi)) return;
    late_requests.sample(link.rdi, packet.opcode);
    late_request_seen = 1;
    late_request_at = $realtime;
  endfunction

  local function void note_capabilities(sideband_packet packet);
    adapter_capabilities_s capabilities = packet.data;
    exchange_result_e result = ExchangeResultAgreed;
    if (packet.direction == SidebandDirectionToRemote) begin
      was_sent = 1;
      has_raw_format = capabilities.raw_format;
    end else begin
      if (!was_heard) heard_first = !was_sent;
      was_heard = 1;
      heard = capabilities;
    end
    if (!was_sent || !was_heard) return;
    if (!has_raw_format) result = ExchangeResultNoRawFormatHere;
    else if (heard.retimer) result = ExchangeResultRetimer;
    else if (!heard.streaming) result = ExchangeResultNoStreaming;
    else if (!heard.raw_format) result = ExchangeResultNoRawFormatThere;
    exchanges.sample(result, heard_first);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    access_settings.sample(item.settings.access_threshold);
    if (item.is_timeout())
      timeouts.sample(item.reports.timeout_reason,
                      item.reports.timeout_waited_for);
  endfunction

  virtual function void note_rdi_word(layer_flit word);
  endfunction

  virtual function void note_fdi_word(layer_flit word);
    if (word.direction != LayerDirectionDownward || !link.is_fdi_behind())
      return;
    old_link_words.sample(link.rdi);
    if (is_active(link.rdi)) situation_log::note("old_word_beside_next_link");
  endfunction
endclass
