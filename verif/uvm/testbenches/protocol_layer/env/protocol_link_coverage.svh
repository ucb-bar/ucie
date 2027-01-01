// Covers the situations around the block
class protocol_link_coverage extends uvm_component implements protocol_watcher;
  `uvm_component_utils(protocol_link_coverage)

  protocol_env_config cfg;

  // Clock without an edge for this many of its periods has stopped
  localparam int unsigned STOPPED_PERIODS = 2;

  virtual protocol_user_if protocol_user_vif;

  local protocol_pins_s last;
  local bit has_run;

  local bit in_stall;
  local stall_moment_e stall_moment;
  local logic [3:0] stall_status;
  local bit begins_at_once;
  local bit has_word;

  local bit opened_first;
  local bit receiver_shut_in_active;

  // LinkReset or Disabled, until FDI is in Active again
  local logic [3:0] way_seen;
  local realtime last_receive_edge;
  local realtime last_transmit_edge;
  local realtime status_since;
  local bit had_transmit_edge;
  local bit had_transmit_pause;
  local bit had_standing_offer;

  // Clock may have an edge in a new state before the control clock samples
  // that state
  local bit had_early_edge;
  local int unsigned edges_in_reset;
  local int unsigned bad_words;
  local logic [3:0] last_request;
  local logic [3:0] status_at_request;

  covergroup moves with function sample(logic [3:0] from_status,
                                        logic [3:0] to_status,
                                        user_wish_e wish_seen);
    option.per_instance = 1;
    option.comment = {"PROT-STATE-002, FDI-STATE-048, FDI-STATE-071, ",
                      "FDI-STATE-128 every transition with every request of the user"};
    move: coverpoint {from_status, to_status} {
      bins reset_to_active       = {{StatusReset, StatusActive}};
      bins reset_to_linkreset    = {{StatusReset, StatusLinkReset}};
      bins reset_to_disabled     = {{StatusReset, StatusDisabled}};
      bins reset_to_linkerror    = {{StatusReset, StatusLinkError}};
      bins active_to_retrain     = {{StatusActive, StatusRetrain}};
      bins active_to_linkreset   = {{StatusActive, StatusLinkReset}};
      bins active_to_disabled    = {{StatusActive, StatusDisabled}};
      bins active_to_linkerror   = {{StatusActive, StatusLinkError}};
      bins retrain_to_active     = {{StatusRetrain, StatusActive}};
      bins retrain_to_linkreset  = {{StatusRetrain, StatusLinkReset}};
      bins retrain_to_disabled   = {{StatusRetrain, StatusDisabled}};
      bins retrain_to_linkerror  = {{StatusRetrain, StatusLinkError}};
      bins linkreset_to_reset    = {{StatusLinkReset, StatusReset}};
      bins linkreset_to_disabled = {{StatusLinkReset, StatusDisabled}};
      bins linkreset_to_error    = {{StatusLinkReset, StatusLinkError}};
      bins disabled_to_reset     = {{StatusDisabled, StatusReset}};
      bins disabled_to_linkerror = {{StatusDisabled, StatusLinkError}};
      bins linkerror_to_reset    = {{StatusLinkError, StatusReset}};
    }
    wish: coverpoint wish_seen;

    // No request is above LinkError, and none is below the one for Active
    move_under_wish: cross move, wish {
      ignore_bins none_above =
          binsof(wish) intersect {UserWishHigherPriorityState} &&
          (binsof(move.reset_to_linkerror) ||
           binsof(move.active_to_linkerror) ||
           binsof(move.retrain_to_linkerror) ||
           binsof(move.linkreset_to_error) ||
           binsof(move.disabled_to_linkerror));
      ignore_bins none_below =
          binsof(wish) intersect {UserWishLowerPriorityState} &&
          (binsof(move.reset_to_active) ||
           binsof(move.retrain_to_active) ||
           binsof(move.linkreset_to_reset) ||
           binsof(move.disabled_to_reset) ||
           binsof(move.linkerror_to_reset));
    }
  endgroup

  covergroup stalls with function sample(stall_moment_e moment_seen,
                                         stall_result_e result_seen);
    option.per_instance = 1;
    option.comment = {"FDI-STALL-001, FDI-STALL-007, FDI-STALL-014, ",
                      "FDI-STALL-017 a stall in every phase of a word"};
    moment: coverpoint moment_seen;
    result: coverpoint result_seen;
    how: cross moment, result;
  endgroup

  covergroup stalls_in_a_row with function sample(logic [3:0] status_seen,
                                                  bit has_word_seen);
    option.per_instance = 1;
    option.comment = {"FDI-STALL-020, FDI-STALL-021 a stall ",
                      "that begins as the acknowledge of the last one falls"};
    leads_to: coverpoint status_seen {
      bins states[] = {StatusActive, StatusRetrain, StatusLinkReset,
                       StatusDisabled, StatusLinkError};
    }
    has_word: coverpoint has_word_seen;
    way: cross leads_to, has_word;
  endgroup

  covergroup resets with function sample(logic [3:0] status_seen,
                                         bit stalling_seen, bit offering_seen);
    option.per_instance = 1;
    option.comment = "FDI-RST-004, FDI-STALL-010 a reset during a transfer or a stall";
    status: coverpoint status_seen {
      bins states[] = {StatusReset, StatusActive, StatusRetrain,
                       StatusLinkReset, StatusDisabled, StatusLinkError};
    }
    stalling: coverpoint stalling_seen;
    offering: coverpoint offering_seen;
  endgroup

  covergroup bring_ups with function sample(bit user_asks_seen,
                                            bit receiver_first_seen);
    option.per_instance = 1;
    option.comment = {"FDI-INIT-012, PROT-STATE-001, FDI-RXACT-009 the requester, ",
                      "and whether the receiver opened before the request"};
    user_asks: coverpoint user_asks_seen;
    receiver_first: coverpoint receiver_first_seen;
    order: cross user_asks, receiver_first;
  endgroup

  covergroup received_words with function sample(logic [3:0] status_seen);
    option.per_instance = 1;
    option.comment = {"FDI-RXACT-014, FDI-XFER-018, FDI-XFER-023 the states ",
                      "in which words arrive"};
    status: coverpoint status_seen {
      bins states[] = {StatusReset, StatusActive, StatusRetrain,
                       StatusLinkError};
    }
  endgroup

  covergroup parked_words with function sample(logic [3:0] status_seen,
                                               bit is_first_edge);
    option.per_instance = 1;
    option.comment = "CONTRACT a word with the first edge of a stopped clock";
    status: coverpoint status_seen {
      bins states[] = {StatusReset, StatusActive, StatusRetrain,
                       StatusLinkError};
    }
    first_edge: coverpoint is_first_edge;
    when_parked: cross status, first_edge;
  endgroup

  covergroup errors with function sample(layer_pins_s pins,
                                         report_enables_s enables_seen);
    option.per_instance = 1;
    option.comment = {"FDI-ERR-014, FDI-ERR-034, FDI-ERR-035, FDI-ERR-039, ",
                      "PROT-ERR-002 errors alone and in one clock"};
    kinds: coverpoint {pins.pl_error, pins.pl_cerror, pins.pl_nferror} {
      bins combinations[] = {[1:7]};
    }
    training: coverpoint pins.pl_trainerror {bins seen = {1};}
    enables: coverpoint enables_seen;
    correctable: cross kinds, enables;
    fatal: cross training, enables;
  endgroup

  // Freedoms that the spec allows and that either side has used
  covergroup freedoms with function sample(freedom_e freedom_seen);
    option.per_instance = 1;
    option.comment = {"FDI-ERR-017, FDI-XFER-002, FDI-XFER-036, ",
                      "FDI-WAKE-026, FDI-WAKE-039, FDI-RXACT-019, ",
                      "FDI-STATE-076, FDI-STATE-125, FDI-INIT-028"};
    freedom: coverpoint freedom_seen;
  endgroup

  covergroup requests with function sample(logic [3:0] request_seen,
                                           bit was_taken_back_seen);
    option.per_instance = 1;
    option.comment = "CONTRACT requests that end before FDI has moved";
    request: coverpoint request_seen {
      bins kinds[] = {RequestActive, RequestRetrain, RequestLinkReset,
                      RequestDisabled};
    }
    was_taken_back: coverpoint was_taken_back_seen;
    ending: cross request, was_taken_back;
  endgroup

  covergroup clocks with function sample(clock_speed_e transmit_seen,
                                         clock_speed_e receive_seen);
    option.per_instance = 1;
    option.comment = "CONTRACT word clocks against the control clock";
    transmit: coverpoint transmit_seen;
    receive: coverpoint receive_seen;
    ratio: cross transmit, receive;
  endgroup

  // Each visit to a state other than Active. Runs with behavior that no real
  // PHY has are excluded. The spec defines no pause in Retrain. Only the
  // contract of the PHY defines that pause, so its bins don't count for the
  // spec.
  covergroup transmit_rests with function sample(logic [3:0] status_seen,
                                                 clock_rest_e rest_seen,
                                                 bit offers_seen);
    option.per_instance = 1;
    option.comment = {"CONTRACT a transmit clock that runs, pauses or is ",
                      "stopped in a state, and an offered word meanwhile"};
    status: coverpoint status_seen {
      bins states[] = {StatusReset, StatusRetrain, StatusLinkReset,
                       StatusDisabled, StatusLinkError};
    }
    rest: coverpoint rest_seen;
    rest_in_state: cross status, rest;

    // Clock paused before the block detected the end of Active
    left_standing: coverpoint status_seen iff (offers_seen) {
      bins states[] = {StatusReset, StatusRetrain, StatusLinkReset,
                       StatusDisabled, StatusLinkError};
    }
  endgroup

  covergroup resets_between_edges with function sample(bit has_edge_seen);
    option.per_instance = 1;
    option.comment = "CONTRACT a whole reset between two edges of tx_clk";
    has_edge: coverpoint has_edge_seen;
  endgroup

  covergroup late_offers with function sample(logic [3:0] status_seen);
    option.per_instance = 1;
    option.comment = "FDI-XFER-004, FDI-XFER-005 lp_irdy after Active";
    status: coverpoint status_seen {
      bins states[] = {StatusReset, StatusRetrain, StatusLinkReset,
                       StatusDisabled, StatusLinkError};
    }
  endgroup

  // FDI doesn't show the user's request in LinkError, where only Active has an
  // effect
  covergroup unasked_exits with function sample(logic [3:0] status_seen,
                                                bit wants_other_seen);
    option.per_instance = 1;
    option.comment = "to Reset without a request, and the requests of the user in it";
    left: coverpoint status_seen {
      bins states[] = {StatusLinkReset, StatusDisabled, StatusLinkError};
    }
    wants_other: coverpoint wants_other_seen;
    left_against_user: cross left, wants_other;
  endgroup

  covergroup presence_ends with function sample(logic [3:0] status_seen);
    option.per_instance = 1;
    option.comment = "FDI-INIT-012 the state in which pl_inband_pres falls";
    status: coverpoint status_seen {
      bins states[] = {StatusReset, StatusLinkReset, StatusDisabled,
                       StatusLinkError};
    }
  endgroup

  covergroup error_lengths with function sample(int unsigned clocks_seen);
    option.per_instance = 1;
    option.comment = "FDI-ERR-014 clocks of pl_error in a row";
    clocks: coverpoint clocks_seen {
      bins one = {1};
      bins two = {2};
      bins more = {[3:$]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    if (!uvm_config_db #(virtual protocol_user_if)::get(this, "", "vif", protocol_user_vif))
      `uvm_fatal("no_interface", "no protocol_user_if named vif")
    if (!uvm_config_db #(protocol_env_config)::get(this, "", "cfg", cfg))
      `uvm_fatal("no_config", "no protocol_env_config named cfg")
    moves = new();
    stalls = new();
    resets = new();
    bring_ups = new();
    errors = new();
    freedoms = new();
    requests = new();
    late_offers = new();
    unasked_exits = new();
    presence_ends = new();
    error_lengths = new();
    if (cfg.has_separate_clocks()) begin
      transmit_rests = new();
      resets_between_edges = new();
      parked_words = new();
      clocks = new();
    end else begin
      received_words = new();
      stalls_in_a_row = new();
    end
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    if (clocks != null)
      clocks.sample(compare_clock(cfg.transmit_period),
                    compare_clock(cfg.receive_period));
  endfunction

  // Watchers aren't called for edges while the block is in reset
  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(posedge protocol_user_vif.reset);
        edges_in_reset = 0;
      end
      forever begin
        @(posedge protocol_user_vif.transmit_clock);
        if (protocol_user_vif.reset) edges_in_reset++;
      end
    join
  endtask

  local function clock_speed_e compare_clock(realtime period);
    if (period < cfg.clock_period) return ClockSpeedFaster;
    return period == cfg.clock_period ? ClockSpeedSame : ClockSpeedSlower;
  endfunction

  // Last clock before the reset is the only record of the previous part of
  // the run
  virtual function void restart();
    if (has_run)
      resets.sample(last.fdi.pl_state_sts,
                    last.fdi.pl_stallreq || last.fdi.lp_stallack,
                    offers_word(last.fdi));
    if (has_run && resets_between_edges != null)
      resets_between_edges.sample(edges_in_reset != 0);
    has_run = 1;
    begin_visit();
    bad_words = 0;
    in_stall = 0;
    opened_first = 0;
    receiver_shut_in_active = 0;
    way_seen = StatusReset;
    last_request = RequestNop;
  endfunction

  virtual function void check_reset_exit(protocol_pins_s now);
  endfunction

  virtual function void check_transmit_reset_exit(protocol_pins_s now,
                                                  protocol_words_s words);
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    last = now;
    if (past.fdi.pl_state_sts != now.fdi.pl_state_sts) note_move(past, now);
    if (is_transmit_late()) begin
      had_transmit_pause = 1;
      if (now.fdi.lp_irdy) had_standing_offer = 1;
    end
    if (past.fdi.pl_inband_pres && !now.fdi.pl_inband_pres)
      presence_ends.sample(now.fdi.pl_state_sts);
    if (now.fdi.pl_error || now.fdi.pl_cerror || now.fdi.pl_nferror ||
        now.fdi.pl_trainerror)
      errors.sample(now.fdi, now.user.enables);
    note_request(past, now);
    follow_stall(past, now);
    note_freedoms(past.fdi, now);
    if (now.fdi.pl_state_sts == StatusReset && is_receiver_active(now.fdi) &&
        now.fdi.lp_state_req != RequestActive) opened_first = 1;
  endfunction

  local function void note_move(protocol_pins_s past, protocol_pins_s now);
    moves.sample(past.fdi.pl_state_sts, now.fdi.pl_state_sts,
                 compare_wish(past.user.requests, now.fdi.pl_state_sts));
    if (past.fdi.pl_state_sts == StatusReset &&
        now.fdi.pl_state_sts == StatusActive)
      bring_ups.sample(asks(past.user, UserRequestActive), opened_first);
    if (now.fdi.pl_state_sts == StatusReset) begin
      opened_first = 0;
      if (past.fdi.lp_state_req != RequestActive)
        unasked_exits.sample(past.fdi.pl_state_sts, wants_other(past.user));
    end
    if (transmit_rests != null && !is_active(past.fdi.pl_state_sts))
      transmit_rests.sample(past.fdi.pl_state_sts, find_rest(),
                            had_standing_offer);
    begin_visit();
  endfunction

  local function bit wants_other(user_pins_s user);
    return (user.requests & ~(user_requests_t'(1) << UserRequestActive)) != 0;
  endfunction

  local function void begin_visit();
    status_since = $realtime;
    had_transmit_edge = had_early_edge;
    had_transmit_pause = 0;
    had_standing_offer = 0;
    had_early_edge = 0;
    last_transmit_edge = status_since;
  endfunction

  // Visit too short for an edge counts as one without a pause. The delay is
  // evaluated before the change of state, because a fast clock may stop at the
  // same time.
  local function clock_rest_e find_rest();
    if (!had_transmit_pause) return ClockRestNone;
    return had_transmit_edge ? ClockRestPaused : ClockRestStopped;
  endfunction

  local function bit is_transmit_late();
    return $realtime - last_transmit_edge >
           STOPPED_PERIODS * cfg.transmit_period;
  endfunction

  local function void note_request(protocol_pins_s past, protocol_pins_s now);
    if (now.fdi.lp_state_req == past.fdi.lp_state_req) return;
    if (last_request != RequestNop)
      requests.sample(last_request,
                      status_at_request == now.fdi.pl_state_sts);
    last_request = now.fdi.lp_state_req;
    status_at_request = now.fdi.pl_state_sts;
  endfunction

  local function void note_freedoms(layer_pins_s past, protocol_pins_s now);
    layer_pins_s pins = now.fdi;
    logic [3:0] status = pins.pl_state_sts;
    if (pins.pl_error && !pins.pl_valid) freedoms.sample(FreedomErrorWithoutWord);
    if (is_active(status) && pins.lp_irdy && !pins.lp_valid)
      freedoms.sample(FreedomReadyWithoutWord);
    if (is_active(status) && past.pl_valid && !pins.pl_valid)
      freedoms.sample(FreedomGapBetweenWords);
    if (status inside {StatusActive, StatusRetrain, StatusLinkError} &&
        pins.lp_wake_req) freedoms.sample(FreedomWakeHeldThrough);
    if (pins.pl_inband_pres && !past.pl_inband_pres)
      freedoms.sample(pins.pl_clk_req ? FreedomPresenceAfterClockRequest
                                      : FreedomPresenceBeforeClockRequest);
    if (status != past.pl_state_sts) receiver_shut_in_active = 0;
    else if (is_active(status)) begin
      if (is_receiver_shut(pins)) receiver_shut_in_active = 1;
      if (is_receiver_active(pins) && receiver_shut_in_active) begin
        freedoms.sample(FreedomReceiverReopened);
        receiver_shut_in_active = 0;
      end
    end
    if (status == StatusRetrain && now.user.requests != 0 &&
        pins.lp_state_req == RequestNop) freedoms.sample(FreedomHeldInRetrain);
    if (status inside {StatusLinkReset, StatusDisabled}) way_seen = status;
    if (status == StatusActive) way_seen = StatusReset;
    if (status == StatusReset && past.lp_state_req == RequestNop &&
        way_seen != StatusReset && pins.lp_state_req == way_seen)
      freedoms.sample(FreedomExitRequestedAgain);
    if (status == StatusReset && !pins.pl_inband_pres &&
        now.user.requests == 0 && pins.lp_state_req == RequestNop)
      freedoms.sample(FreedomTrainingDelayed);
  endfunction

  local function void follow_stall(protocol_pins_s past, protocol_pins_s now);
    if (now.fdi.pl_stallreq && !past.fdi.pl_stallreq &&
        is_active(now.fdi.pl_state_sts)) begin
      in_stall = 1;
      stall_moment = find_moment(past.fdi, now.fdi);
      stall_status = now.fdi.pl_state_sts;
      begins_at_once = past.fdi.lp_stallack;
      has_word = now.user.word_valid;
      return;
    end
    if (!in_stall) return;
    if (now.fdi.pl_state_sts == StatusLinkError)
      end_stall(StallResultAborted, now.fdi);
    else if (now.fdi.pl_state_sts != stall_status)
      end_stall(past.fdi.lp_stallack ? StallResultStateLeft : StallResultEndedFirst,
                now.fdi);
    else if (!now.fdi.pl_stallreq && now.fdi.pl_trdy)
      end_stall(StallResultLinkResumed, now.fdi);
  endfunction

  local function void end_stall(stall_result_e result, layer_pins_s pins);
    stalls.sample(stall_moment, result);
    if (begins_at_once && stalls_in_a_row != null)
      stalls_in_a_row.sample(pins.pl_state_sts, has_word);
    in_stall = 0;
  endfunction

  // With three clocks this is the situation in the control clock
  local function stall_moment_e find_moment(layer_pins_s past,
                                            layer_pins_s now);
    if (!offers_word(now)) return StallMomentFoundNoWord;
    if (moves_word(now)) return StallMomentFoundMovingWord;
    return offers_word(past) && !moves_word(past) ? StallMomentFoundWaitingWord
                                                  : StallMomentFoundNewWord;
  endfunction

  virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
    if (now.fdi.pl_state_sts != last.fdi.pl_state_sts) had_early_edge = 1;
    else begin
      if (is_transmit_late()) had_transmit_pause = 1;
      had_transmit_edge = 1;
      last_transmit_edge = $realtime;
    end
    if (now.fdi.lp_irdy && !is_active(now.fdi.pl_state_sts))
      late_offers.sample(now.fdi.pl_state_sts);
  endfunction

  virtual function void check_receive_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s words);
    bit is_first_edge = $realtime - last_receive_edge >
                        STOPPED_PERIODS * cfg.receive_period;
    last_receive_edge = $realtime;
    if (now.fdi.pl_error) bad_words++;
    else if (bad_words != 0) begin
      error_lengths.sample(bad_words);
      bad_words = 0;
    end
    if (!now.fdi.pl_valid || !now.fdi.pl_rx_active_req ||
        !now.fdi.lp_rx_active_sts) return;
    if (parked_words != null)
      parked_words.sample(now.fdi.pl_state_sts, is_first_edge);
    else received_words.sample(now.fdi.pl_state_sts);
  endfunction

  virtual function void check_end();
  endfunction
endclass
