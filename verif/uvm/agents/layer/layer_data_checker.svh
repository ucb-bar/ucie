// Checks the data of the Upper Layer and the link status that the Lower Layer
// reports
class layer_data_checker extends layer_checker;
  `uvm_component_utils(layer_data_checker)

  // Upper Layer samples a new state at one clock edge and changes its pins
  // with that edge
  localparam int unsigned REACTION_CLOCKS = 1;

  // pl_state_sts belongs to the control clock, and the spec doesn't define in
  // which clock lp_irdy has to fall. With a separate data clock, the data path
  // receives the state one control clock later, through a synchronizer.
  localparam int unsigned SYNCHRONIZER_CLOCKS = 3;

  layer_link_status link;

  local int unsigned beats;

  // In data clocks. With separate clocks the count starts at the control clock
  // that sampled the state.
  local int unsigned clocks_in_state;
  local logic [3:0] control_clock_state_q;
  local logic [3:0] control_clock_state;
  local realtime state_seen_time;

  // In data clocks, since the interface above the Upper Layer left Active
  local int unsigned clocks_since_above;

  local bit had_linkerror;

  // Times in which the data path may still use the state Active, or a state
  // other than Active
  local crossing_round active_round;
  local crossing_round pause_round;

  // Only after such an error may an offer continue into Reset
  local bit had_error_since_active;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    active_round = crossing_round::type_id::create("active_round");
    pause_round = crossing_round::type_id::create("pause_round");
  endfunction

  virtual function void restart();
    beats = 0;
    had_linkerror = 0;
    clocks_in_state = 0;
    clocks_since_above = clocks_to_react(StatusLinkError);
    link.may_show_words = 0;
    control_clock_state_q = StatusReset;
    control_clock_state = StatusReset;
    state_seen_time = $realtime;
    active_round.edges = cfg.crossing_edges;
    pause_round.edges = cfg.crossing_edges;
    active_round.clear();
    pause_round.clear();
    had_error_since_active = 0;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    bit is_moving = past.pl_state_sts != now.pl_state_sts;
    check_reports(past, now);
    active_round.note_control_edge(is_active(now.pl_state_sts));
    pause_round.note_control_edge(!is_active(now.pl_state_sts));
    if (is_active(now.pl_state_sts)) had_error_since_active = 0;
    else if (now.pl_state_sts == StatusLinkError) had_error_since_active = 1;
    if (is_moving) begin
      clocks_in_state = 0;
      control_clock_state_q = past.pl_state_sts;
      control_clock_state = now.pl_state_sts;
      state_seen_time = $realtime;
    end
    if (is_moving && now.pl_state_sts == StatusActive)
      `AGENT_CHECK_RULE(LayerLinkWidthDefined, now.pl_lnk_cfg != '1,
                  ("expected a defined pl_lnk_cfg, actual 0b%03b",
                   now.pl_lnk_cfg))
    if (cfg.has_retimer_pins)
      `AGENT_CHECK_RULE(LayerNoRetimerCredit, !now.lp_retimer_crd && !now.pl_retimer_crd,
                  ("expected no credit without a Retimer, actual lp 0b%0b pl 0b%0b",
                   now.lp_retimer_crd, now.pl_retimer_crd))
  endfunction

  virtual function void check_transmit_clock(layer_pins_s past,
                                             layer_pins_s now);
    active_round.note_transmit_edge(is_active(now.pl_state_sts));
    pause_round.note_transmit_edge(!is_active(now.pl_state_sts));
    check_flit(past, now);
    if ($realtime > state_seen_time) clocks_in_state++;
    follow_side_above(now);
    if (now.pl_state_sts == StatusReset && has_round_trip())
      check_late_offer(now);
    else if (now.pl_state_sts == StatusReset && !has_left_linkerror())
      check_quiet_reset(now);
    else if (knows_state(now) && !link.may_show_words)
      check_data_state(now);
    if (now.pl_trdy)
      `AGENT_CHECK_RULE(LayerReadyOnlyInActive,
                  is_active(now.pl_state_sts) || may_drain(now),
                  ("expected pl_trdy 0 in %s, actual 1 with %s",
                   status_name(now.pl_state_sts),
                   now.lp_valid && now.lp_irdy ? "a word that it takes"
                                               : "no word on offer"))
  endfunction

  // Upper Layer has to "clean up the data path" once it "has sampled
  // LinkError", without a time limit in the spec. A word may stay until the
  // interface above has left Active, and then for the usual number of clocks.
  local function void follow_side_above(layer_pins_s now);
    if (link.is_up_above) clocks_since_above = 0;
    else if (clocks_since_above < clocks_to_react(StatusLinkError))
      clocks_since_above++;
    link.may_show_words =
        now.pl_state_sts == StatusLinkError &&
        clocks_since_above < clocks_to_react(StatusLinkError);
  endfunction

  // "only if pl_state_sts is Active or when performing the" stall handshake in
  // LinkError, regardless of the clock of the data
  local function bit may_drain(layer_pins_s now);
    return now.pl_state_sts == StatusLinkError &&
           (now.pl_stallreq || now.lp_stallack);
  endfunction

  local function bit has_round_trip();
    return cfg.has_separate_clocks && cfg.crossing_edges != 0;
  endfunction

  local function bit knows_state(layer_pins_s now);
    if (has_round_trip()) return !active_round.is_lately();
    return control_clock_state == now.pl_state_sts &&
           clocks_in_state >= clocks_to_react(now.pl_state_sts);
  endfunction

  // Flit starts when it is offered and ends with its last transfer. After a
  // short Retrain, an offer that was not accepted may still be withdrawn.
  local function void check_flit(layer_pins_s past, layer_pins_s now);
    bit is_offered = past.lp_valid && past.lp_irdy;
    if (!is_active(past.pl_state_sts)) beats = 0;
    else if (is_offered && past.pl_trdy) beats = (beats + 1) % cfg.flit_beats;
    if (is_active(past.pl_state_sts) && is_active(now.pl_state_sts) &&
        (beats != 0 || is_offered && !past.pl_trdy && !may_take_back()))
      `AGENT_CHECK_RULE(LayerFlitWithoutBubble, now.lp_valid && now.lp_irdy,
                  ("expected lp_valid and lp_irdy 1 in a Flit, actual 0b%0b 0b%0b",
                   now.lp_valid, now.lp_irdy))
  endfunction

  // Data path may receive the end of Active after the state has returned to
  // Active
  local function bit may_take_back();
    return has_round_trip() && pause_round.is_lately();
  endfunction

  // "it is permitted for lp_irdy to be asserted for a few clocks" after
  // LinkError. These are data clocks, as the pin only changes with them. A
  // change of state in between doesn't restart the count.
  local function void check_late_offer(layer_pins_s now);
    `AGENT_CHECK_RULE(LayerNoDataInReset,
                !now.lp_irdy ||
                had_error_since_active && active_round.is_lately(),
                ("expected lp_irdy 0 in Reset, actual 1 %s, %s",
                 had_error_since_active ? "after LinkError"
                                        : "without LinkError since Active",
                 active_round.is_lately() ? "within the round trip"
                                          : "after the round trip"))
  endfunction

  // Spec doesn't define when a Flit that was not accepted before a Retrain
  // has to be removed. The Adapter also keeps its data path until FDI is in
  // LinkReset or Disabled.
  local function bit must_be_clear(logic [3:0] status);
    case (status)
      // Testbench model may clean up its data path slowly
      StatusLinkError:                 return cfg.holds_word_percent == 0;
      StatusLinkReset, StatusDisabled: return cfg.config_location == SidebandLocationFdi;
      default:                         return 0;
    endcase
  endfunction

  // At a data clock edge the state can be newer than at the last control clock
  // edge
  local function bit has_left_linkerror();
    return (control_clock_state == StatusReset ? control_clock_state_q : control_clock_state) ==
           StatusLinkError;
  endfunction

  // "lp_irdy must not be presented when pl_state_sts is Reset except when the
  // status transitions from LinkError to Reset". The spec allows no additional
  // clocks here, regardless of the clock of the data. Active never changes
  // directly to Reset, so the Upper Layer has already sampled the end of the
  // link.
  local function void check_quiet_reset(layer_pins_s now);
    `AGENT_CHECK_RULE(LayerNoDataInReset, !now.lp_irdy,
                ("expected lp_irdy 0 in Reset, actual 1"))
  endfunction

  // Only for the change from LinkError to Reset "it is permitted for lp_irdy to
  // be asserted for a few clocks"
  local function int unsigned clocks_to_react(logic [3:0] status);
    clocks_to_react = REACTION_CLOCKS;
    if (cfg.has_separate_clocks) clocks_to_react += SYNCHRONIZER_CLOCKS;
    if (status == StatusReset && control_clock_state_q == StatusLinkError)
      clocks_to_react += cfg.data_clocks_after_linkerror;
  endfunction

  local function void check_data_state(layer_pins_s now);
    bit is_draining = now.pl_state_sts == StatusLinkError && now.pl_stallreq;
    if (now.pl_state_sts == StatusReset) check_quiet_reset(now);
    else if (!is_draining && must_be_clear(now.pl_state_sts))
      `AGENT_CHECK_RULE(LayerDataEndsWithActive, !now.lp_irdy && !now.lp_valid,
                  ("expected lp_irdy 0 and lp_valid 0 in %s, actual 0b%0b 0b%0b",
                   status_name(now.pl_state_sts), now.lp_irdy, now.lp_valid))
  endfunction

  // pl_trainerror "remains asserted until RDI exits the LinkError state to
  // Reset state". The spec doesn't define how soon after that the pin has to
  // fall.
  local function void check_training_error(layer_pins_s past, layer_pins_s now);
    if (now.pl_trainerror && !past.pl_trainerror) had_linkerror = 0;
    if (now.pl_state_sts == StatusLinkError) had_linkerror = 1;
    if (past.pl_trainerror)
      `AGENT_CHECK_RULE(LayerTrainErrorHeldUntilReset, now.pl_trainerror ||
                  had_linkerror && now.pl_state_sts == StatusReset,
                  ("expected pl_trainerror 1 until LinkError went to Reset, %s",
                   $sformatf("actual 0 in %s, LinkError seen 0b%0b",
                             status_name(now.pl_state_sts), had_linkerror)))
  endfunction

  local function void check_reports(layer_pins_s past, layer_pins_s now);
    check_training_error(past, now);
    if (now.pl_max_speedmode != past.pl_max_speedmode)
      `AGENT_CHECK_RULE(LayerMaxSpeedChangesOnlyInReset,
                  past.pl_state_sts == StatusReset ||
                  now.pl_state_sts == StatusReset,
                  ("expected pl_max_speedmode to change in Reset, actual %s",
                   status_name(now.pl_state_sts)))
    else if (is_active(now.pl_state_sts) && !is_active(past.pl_state_sts))
      void'(evaluate(LayerMaxSpeedChangesOnlyInReset, 1));
  endfunction
endclass
