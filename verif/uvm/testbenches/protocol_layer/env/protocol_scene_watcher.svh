// Reports when a situation that a test needs has occurred. The decision uses
// the pins, because a sequence only has its own requests.
class protocol_scene_watcher extends uvm_component implements protocol_watcher;
  protocol_env_config cfg;

  local bit was_seen[protocol_scene_e];
  local bit was_made[string];
  local bit was_asked_as_reset_came[logic [3:0]];

  // Indexed by the last state that ended in Reset
  local bit was_asked_before[logic [3:0]];
  local bit wake_was_answered[logic [3:0]];
  local bit was_reset[logic [3:0]];
  local bit was_reset_in_stall;

  // Offer that was present while the transmit clock was stopped
  local bit has_stood[logic [3:0]];
  local realtime last_transmit_edge;
  local bit had_word[logic [3:0]];

  // Last clock before a reset
  local bit has_run;
  local layer_pins_s last;
  local int unsigned stall_clocks;

  // Same limits as in the coverage
  localparam int unsigned QUICK_LEAST = 2;
  localparam int unsigned QUICK_MOST = 5;

  // Conditions of the present bring-up
  local bit is_active_asked;
  local bit is_open_first;
  local bit is_retrain_held;

  // Training in a state in which the clock may stop
  local bit is_training;

  // Last offered word was waiting when the link went down
  local bit was_left_waiting;
  local bit went_down_since;

  `uvm_component_utils(protocol_scene_watcher)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function bit has_seen(protocol_scene_e scene);
    return was_seen.exists(scene);
  endfunction

  function bit has_answered_wake_in(state_status_e status);
    return wake_was_answered.exists(status);
  endfunction

  function bit has_reset_in(state_status_e status);
    return was_reset.exists(status);
  endfunction

  function bit has_reset_in_stall();
    return was_reset_in_stall;
  endfunction

  function bit has_moved(state_status_e from, state_status_e to,
                         user_wish_e wish);
    return was_made.exists(name_of(from, to, wish));
  endfunction

  // Request for Active was visible in the clock in which this state ended
  function bit has_asked_as_reset_came(state_status_e from);
    return was_asked_as_reset_came.exists(from);
  endfunction

  function bit was_asked_before_reset_came(state_status_e from);
    return was_asked_before.exists(from) && was_asked_before[from];
  endfunction

  function bit has_stood_in(state_status_e status);
    return has_stood.exists(status);
  endfunction

  function bit has_word_in(state_status_e status);
    return had_word.exists(status);
  endfunction

  local function string name_of(logic [3:0] from, logic [3:0] to,
                                user_wish_e wish);
    return $sformatf("0x%h 0x%h %s", from, to, wish.name());
  endfunction

  virtual function void restart();
    if (has_run) begin
      was_reset[last.pl_state_sts] = 1;
      if (last.pl_stallreq || last.lp_stallack) was_reset_in_stall = 1;
    end
    has_run = 0;
    stall_clocks = 0;
    is_active_asked = 0;
    is_open_first = 0;
    is_retrain_held = 0;
    is_training = 0;
    was_left_waiting = 0;
    went_down_since = 0;
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    if (past.fdi.pl_state_sts != now.fdi.pl_state_sts) note_move(past, now);
    if (!is_active(now.fdi.pl_state_sts) && now.fdi.lp_irdy &&
        $realtime - last_transmit_edge >
            protocol_link_coverage::STOPPED_PERIODS * cfg.transmit_period)
      has_stood[now.fdi.pl_state_sts] = 1;
    follow_bring_up(past, now.fdi);
    follow_retrain_request(past, now);
    follow_training(past.fdi, now.fdi);
    follow_stall(past.fdi, now.fdi);
    if (now.fdi.pl_wake_ack && !past.fdi.pl_wake_ack)
      wake_was_answered[now.fdi.pl_state_sts] = 1;
    has_run = 1;
    last = now.fdi;
  endfunction

  local function void note_move(protocol_pins_s past, protocol_pins_s now);
    logic [3:0] from = past.fdi.pl_state_sts;
    logic [3:0] to = now.fdi.pl_state_sts;
    was_made[name_of(from, to, compare_wish(past.user.requests, to))] = 1;
    if (to == StatusReset)
      was_asked_before[from] = past.fdi.lp_state_req == RequestActive;
    if (to == StatusReset && past.fdi.lp_state_req != RequestActive &&
        now.fdi.lp_state_req == RequestActive)
      was_asked_as_reset_came[from] = 1;
    last_transmit_edge = $realtime;
  endfunction

  local function void follow_stall(layer_pins_s past, layer_pins_s now);
    if (now.lp_stallack && !past.lp_stallack) begin
      if (stall_clocks inside {[QUICK_LEAST:QUICK_MOST]})
        was_seen[ProtocolSceneStallAnsweredEarly] = 1;
      stall_clocks = 0;
    end else if (now.pl_stallreq && !now.lp_stallack) stall_clocks++;
  endfunction

  local function void follow_bring_up(protocol_pins_s earlier,
                                      layer_pins_s now);
    layer_pins_s past = earlier.fdi;
    if (past.pl_state_sts == StatusReset &&
        now.pl_state_sts == StatusActive && is_open_first)
      was_seen[asks(earlier.user, UserRequestActive) ?
               ProtocolSceneReceiverOpenFirst : ProtocolSceneReceiverOpenWithNothingRequested] = 1;
    if (now.pl_state_sts != StatusReset) return;
    if (past.pl_state_sts != StatusReset) begin
      is_active_asked = 0;
      is_open_first = 0;
    end

    // Request that ended the previous state is still visible in the first
    // clock
    if (now.lp_state_req == RequestActive &&
        past.lp_state_req != RequestActive) is_active_asked = 1;
    if (now.pl_rx_active_req && now.lp_rx_active_sts && !past.lp_rx_active_sts)
      is_open_first = !is_active_asked;
  endfunction

  // Request for Retrain that was asserted for the whole visit to Reset
  local function void follow_retrain_request(protocol_pins_s past,
                                             protocol_pins_s now);
    if (past.fdi.pl_state_sts == StatusReset &&
        now.fdi.pl_state_sts == StatusActive && is_retrain_held)
      was_seen[ProtocolSceneActiveDespiteRetrainRequest] = 1;
    is_retrain_held = now.fdi.pl_state_sts == StatusReset &&
        asks(now.user, UserRequestRetrain) &&
        (is_retrain_held || past.fdi.pl_state_sts != StatusReset);
  endfunction

  local function void follow_training(layer_pins_s past, layer_pins_s now);
    bit is_gated = permits_clock_gating(past.pl_state_sts) &&
                   permits_clock_gating(now.pl_state_sts);
    if (is_training && is_gated && !now.pl_phyinrecenter && !past.lp_clk_ack)
      was_seen[ProtocolSceneTrainingEndsFirst] = 1;
    is_training = is_gated && now.pl_phyinrecenter;
  endfunction

  virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
    logic [3:0] status = now.fdi.pl_state_sts;

    // After a change of state the edge belongs to the new state
    if (status == last.pl_state_sts) last_transmit_edge = $realtime;
    if (offers_word(now.fdi)) begin
      was_left_waiting = !now.fdi.pl_trdy;
      went_down_since = 0;
    end
    if (is_link_down(status)) went_down_since = 1;
    if (is_active(status) && now.fdi.pl_stallreq && now.fdi.lp_stallack &&
        now.user.word_valid && was_left_waiting && went_down_since)
      was_seen[ProtocolSceneNewWordInStall] = 1;

    // First clock is the critical one, because the block still operates as
    // in Active. With three clocks this takes longer.
    if (status == StatusLinkError && moves_word(now.fdi) &&
        (past.fdi.pl_state_sts != StatusLinkError ||
         cfg.has_separate_clocks())) was_seen[ProtocolSceneWordTakenIntoLinkError] = 1;
  endfunction

  virtual function void check_reset_exit(protocol_pins_s now);
  endfunction

  virtual function void check_transmit_reset_exit(protocol_pins_s now,
                                                  protocol_words_s words);
  endfunction

  virtual function void check_receive_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s words);
    if (now.fdi.pl_valid) had_word[now.fdi.pl_state_sts] = 1;
    if (!now.fdi.pl_error || !now.fdi.pl_valid) return;
    if (now.fdi.pl_state_sts == StatusReset) was_seen[ProtocolSceneBadWordInReset] = 1;
    if (now.fdi.pl_state_sts == StatusRetrain)
      was_seen[ProtocolSceneBadWordInRetrain] = 1;
  endfunction

  virtual function void check_end();
  endfunction
endclass
