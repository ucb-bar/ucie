// Checks the stall handshake, and that the link only leaves Active through this
// handshake
class layer_stall_checker extends layer_checker;
  `uvm_component_utils(layer_stall_checker)

  // Stall was acknowledged, and no data has been transferred since
  local bit is_stalled;

  // State has already changed once during this handshake
  local bit stall_state_changed;

  // Handshake around the last change of state has ended
  local bit moved_in_stall;
  local bit has_ended;
  local int unsigned beats;
  local int unsigned clocks_offered;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void restart();
    is_stalled = 0;
    moved_in_stall = 0;
    beats = 0;
    clocks_offered = 0;
  endfunction

  // "A rising edge on pl_stallreq must only occur when lp_stallack is
  // de-asserted". This includes the clock in which lp_stallack falls.
  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    check_handshake("pl_stallreq", LayerStallRequestRiseWithoutAcknowledge,
                    LayerStallRequestFallAfterAcknowledge,
                    LayerStallAcknowledgeRiseAfterRequest, LayerStallAcknowledgeFallAfterRequest,
                    past.pl_stallreq, now.pl_stallreq,
                    past.lp_stallack, now.lp_stallack,
                    cfg.has_separate_clocks, 1);

    // Short acknowledge may not contain an edge of the data clock
    if (cfg.has_separate_clocks) check_silence(now);
    check_start(past, now);
    if (now.lp_stallack && !past.lp_stallack) begin
      is_stalled = 1;
      stall_state_changed = 0;
    end
    if (!now.lp_stallack && !now.pl_stallreq) has_ended = 1;
    check_exit(past, now);

    // If pl_trdy is asserted before the state changes, the stall has ended
    if (!now.lp_stallack && (stall_state_changed || now.pl_trdy && !now.pl_stallreq))
      is_stalled = 0;
  endfunction

  // Stall is used "to interrupt the Flit transfers" and has to be used "when
  // exiting Active state". In LinkError the spec leaves it to the Lower Layer
  // with "If the lower layer decides to perform a" stall. The RDI controller of
  // this design never does this.
  local function void check_start(layer_pins_s past, layer_pins_s now);
    bit is_failed = past.pl_state_sts == StatusLinkError;
    if (!now.pl_stallreq || past.pl_stallreq) return;
    `AGENT_CHECK_RULE(LayerStallRequestFromActive,
                is_active(past.pl_state_sts) || is_failed,
                ("expected Active or PMNAK before pl_stallreq, actual %s",
                 status_name(past.pl_state_sts)))
    if (!cfg.may_stall_in_linkerror)
      `AGENT_CHECK_RULE(LayerNoStallInLinkError, !is_failed,
                  ("expected no pl_stallreq in LinkError, %s, actual one",
                   "a rule of this design"))
  endfunction

  // lp_stallack belongs to the data clock, like the data that it stops
  virtual function void check_transmit_clock(layer_pins_s past,
                                             layer_pins_s now);
    count_beats(past);
    check_acceptance(now);
    check_silence(now);
    if (now.lp_stallack && !past.lp_stallack && is_active(now.pl_state_sts))
      `AGENT_CHECK_RULE(LayerStallAcknowledgeAtFlitEnd, beats == 0,
                  ("expected a whole Flit at lp_stallack, actual %0d of %0d",
                   beats, cfg.flit_beats))
  endfunction

  local function void check_silence(layer_pins_s now);
    if (!now.lp_stallack) return;
    `AGENT_CHECK_RULE(LayerStallStopsData, !now.lp_valid && !now.lp_irdy,
                ("expected lp_valid 0 and lp_irdy 0, actual 0b%0b and 0b%0b",
                 now.lp_valid, now.lp_irdy))
  endfunction

  // "While pl_stallreq is asserted, any data presented on the interface must be
  // accepted by the physical layer until the rising edge of lp_stallack". The
  // spec has no time limit and this one belongs to the testbench, so check the
  // waveform of a failure first.
  local function void check_acceptance(layer_pins_s now);
    bit must_accept_data = now.pl_stallreq && !now.lp_stallack && now.lp_valid &&
                  now.lp_irdy && is_active(now.pl_state_sts);
    if (must_accept_data && !now.pl_trdy) begin
      clocks_offered++;
      if (clocks_offered != cfg.stall_accept_clocks) return;
    end
    if (must_accept_data)
      `AGENT_CHECK_RULE(LayerStallPendingWordAccepted, now.pl_trdy,
                  ("expected pl_trdy in %0d clocks, the testbench's own limit, %s",
                   cfg.stall_accept_clocks, "actual none"))
    clocks_offered = must_accept_data && !now.pl_trdy ? clocks_offered : 0;
  endfunction

  local function void count_beats(layer_pins_s past);
    if (!is_active(past.pl_state_sts)) beats = 0;
    else if (past.lp_valid && past.lp_irdy && past.pl_trdy)
      beats = (beats + 1) % cfg.flit_beats;
  endfunction

  local function void check_exit(layer_pins_s past, layer_pins_s now);
    logic [3:0] from = past.pl_state_sts;
    logic [3:0] to = now.pl_state_sts;
    if (from == to) return;
    if (needs_stall(from, to))
      `AGENT_CHECK_RULE(LayerStallBeforeActiveExit, is_stalled,
                  ("expected a stall handshake between %s and %s, actual none",
                   status_name(from), status_name(to)))
    check_move(past, now);
    stall_state_changed = 1;
  endfunction

  // "State transition is considered complete after pl_state_sts update and
  // lp_stallack de-assertion". LinkError waits for no handshake. A handshake
  // that is active on the way into or out of PMNAK belongs to the next exit
  // from Active.
  local function void check_move(layer_pins_s past, layer_pins_s now);
    if (is_active(past.pl_state_sts) && is_active(now.pl_state_sts)) return;
    if (moved_in_stall && now.pl_state_sts != StatusLinkError)
      `AGENT_CHECK_RULE(LayerStallEndsBetweenStateChanges, has_ended,
                  ("expected the end of the stall for %s before %s, actual %s",
                   status_name(past.pl_state_sts),
                   status_name(now.pl_state_sts), "none"))
    moved_in_stall = past.pl_stallreq || past.lp_stallack;
    has_ended = !now.pl_stallreq && !now.lp_stallack;
  endfunction
endclass
