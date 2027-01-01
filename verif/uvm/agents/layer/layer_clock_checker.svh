// Checks both clock ungating handshakes and the pins that depend on them
class layer_clock_checker extends layer_checker;
  `uvm_component_utils(layer_clock_checker)

  // Whether the Upper Layer's clock was confirmed since each of these events
  local bit presence_clock_confirmed;
  local bit linkerror_clock_confirmed;
  local bit linkerror_needs_clock;

  // State of the handshake that follows a rise of pl_phyinrecenter. It is still
  // pending, it has not been requested for this many clocks, or an acknowledge
  // rose while the level was asserted.
  local bit recenter_is_owed;
  local int unsigned recenter_unasked_clocks;
  local bit recenter_clock_confirmed;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void restart();
    presence_clock_confirmed = 0;
    recenter_is_owed = 0;
    linkerror_needs_clock = 0;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    check_handshake("lp_wake_req", LayerWakeRequestRiseWithoutAcknowledge,
                    LayerWakeRequestFallAfterAcknowledge,
                    LayerWakeAcknowledgeRiseAfterRequest, LayerWakeAcknowledgeFallAfterRequest,
                    past.lp_wake_req, now.lp_wake_req,
                    past.pl_wake_ack, now.pl_wake_ack);
    check_handshake("pl_clk_req", LayerClockRequestRiseWithoutAcknowledge,
                    LayerClockRequestFallAfterAcknowledge,
                    LayerClockAcknowledgeRiseAfterRequest, LayerClockAcknowledgeFallAfterRequest,
                    past.pl_clk_req, now.pl_clk_req,
                    past.lp_clk_ack, now.lp_clk_ack);
    note_confirmation(past, now);
    judge_training(past, now);
    check_wake_uses(past, now);
    check_clock_uses(past, now);
    if (past.pl_state_sts != now.pl_state_sts) check_exit(past, now);
  endfunction

  local function void note_confirmation(layer_pins_s past, layer_pins_s now);
    if (now.pl_inband_pres != past.pl_inband_pres) presence_clock_confirmed = 0;
    if (!now.pl_clk_req || !now.lp_clk_ack) return;
    presence_clock_confirmed = 1;
    linkerror_clock_confirmed = 1;
  endfunction

  // Handshake is due from the rise on, and a level that falls first doesn't
  // cancel it. pl_clk_req can't rise again before an old acknowledge falls, so
  // the count starts there. If both are high at the rise, the clock already
  // runs. If the clock stops while the level is asserted, a new handshake is
  // due unless one began during the level.
  local function void judge_training(layer_pins_s past, layer_pins_s now);
    bit begins = now.pl_phyinrecenter && !past.pl_phyinrecenter;
    bit is_gated = permits_clock_gating(past.pl_state_sts) &&
                   permits_clock_gating(now.pl_state_sts);
    if (begins) recenter_clock_confirmed = 0;
    if (now.lp_clk_ack && !past.lp_clk_ack) recenter_clock_confirmed = 1;
    if (begins || now.pl_phyinrecenter && !recenter_clock_confirmed &&
        past.lp_clk_ack && !now.lp_clk_ack) begin
      if (!recenter_is_owed) recenter_unasked_clocks = 0;
      recenter_is_owed = 1;
    end

    // If the level ends in a state without clock gating, the Upper Layer has
    // sampled it without a handshake
    if (!is_gated && !now.pl_phyinrecenter) recenter_is_owed = 0;
    if (!recenter_is_owed) return;
    if (now.pl_clk_req && now.lp_clk_ack) begin
      recenter_is_owed = 0;
      if (!past.lp_clk_ack) void'(evaluate(LayerClockWithRecenter, 1));
      return;
    end
    if (!is_gated || now.pl_clk_req || now.lp_clk_ack) return;
    recenter_unasked_clocks++;
    if (recenter_unasked_clocks <= RECENTER_REQUEST_CLOCKS) return;
    recenter_is_owed = 0;
    `AGENT_CHECK_RULE(LayerClockWithRecenter, 0,
                ("expected pl_clk_req %0d clocks after pl_phyinrecenter, %s",
                 RECENTER_REQUEST_CLOCKS, "the testbench's own limit, actual none"))
  endfunction

  local function void check_wake_uses(layer_pins_s past, layer_pins_s now);
    if (permits_clock_gating(past.pl_state_sts) &&
        permits_clock_gating(now.pl_state_sts)) begin
      if (now.lp_state_req != past.lp_state_req &&
          now.lp_state_req != RequestNop)
        `AGENT_CHECK_RULE(LayerWakeWithRequest, now.lp_wake_req,
                    ("expected lp_wake_req 1 with %s, actual 0",
                     request_name(now.lp_state_req)))
      if (now.lp_linkerror && !past.lp_linkerror)
        `AGENT_CHECK_RULE(LayerWakeWithLinkError, now.lp_wake_req,
                    ("expected lp_wake_req 1 with lp_linkerror, actual 0"))
    end
    if (now.lp_cfg_vld || now.lp_cfg_crd)
      `AGENT_CHECK_RULE(LayerWakeBeforeConfig, now.lp_wake_req && now.pl_wake_ack,
                  ("expected the wake handshake around lp_cfg, actual 0b%0b 0b%0b",
                   now.lp_wake_req, now.pl_wake_ack))
  endfunction

  local function void check_clock_uses(layer_pins_s past, layer_pins_s now);

    // Layer only gates its clock after it has sampled the state
    bit is_gated = permits_clock_gating(past.pl_state_sts) &&
                   permits_clock_gating(now.pl_state_sts);
    if (now.pl_cfg_vld || now.pl_cfg_crd)
      `AGENT_CHECK_RULE(LayerClockBeforeConfig, now.pl_clk_req && now.lp_clk_ack,
                  ("expected the clock handshake around pl_cfg, actual 0b%0b 0b%0b",
                   now.pl_clk_req, now.lp_clk_ack))
    if (is_gated && (now.pl_cerror && !past.pl_cerror ||
                     now.pl_nferror && !past.pl_nferror))
      `AGENT_CHECK_RULE(LayerClockBeforeErrorReport, now.pl_clk_req && now.lp_clk_ack,
                  ("expected the clock handshake before errors, actual 0b%0b 0b%0b",
                   now.pl_clk_req, now.lp_clk_ack))
  endfunction

  local function void check_exit(layer_pins_s past, layer_pins_s now);
    logic [3:0] from = past.pl_state_sts;
    logic [3:0] to = now.pl_state_sts;
    bit leaves_sleep = from == StatusReset || is_power_management(from);
    if (linkerror_needs_clock)
      `AGENT_CHECK_RULE(LayerClockWithLinkError, linkerror_clock_confirmed,
                  ("expected the clock handshake with LinkError, actual none"))
    linkerror_needs_clock = 0;
    if (!leaves_sleep) return;
    if (to == StatusLinkError) begin
      // Upper Layer needs no handshake for a LinkError that it requested
      linkerror_needs_clock = !past.lp_linkerror && !now.lp_linkerror;
      linkerror_clock_confirmed = now.pl_clk_req && now.lp_clk_ack;
      return;
    end
    `AGENT_CHECK_RULE(LayerClockBeforeExit, past.pl_clk_req,
                ("expected pl_clk_req 1 before %s ends, actual 0",
                 status_name(from)))
    if (is_active(to))
      `AGENT_CHECK_RULE(LayerClockWithPresence, presence_clock_confirmed,
                  ("expected the clock handshake with pl_inband_pres, %s",
                   "actual none"))
  endfunction
endclass
