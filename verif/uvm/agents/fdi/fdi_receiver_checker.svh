typedef enum int {
  FdiReceiverRequestRise,
  FdiReceiverRequestFall,
  FdiReceiverStatusRise,
  FdiReceiverStatusFall,
  FdiReceiverRequestState,
  FdiReceiverOpenForActive,
  FdiReceiverClosedForExit,
  FdiReceiverClosedWhenDown,
  FdiReceiverClosedAfterLinkError,
  FdiReceiverClockWithReceiver,
  FdiReceiverValidToOpenReceiver,
  FdiReceiverErrorToOpenReceiver
} fdi_receiver_rule_e;

// Checks the receiver handshake of the Protocol Layer, and the data and state
// changes that depend on it
class fdi_receiver_checker extends layer_pin_checker #(fdi_receiver_rule_e);
  `uvm_component_utils(fdi_receiver_checker)

  // Edge of pl_rx_active_req while the Protocol Layer's clock may be gated,
  // and whether the clock was confirmed after it
  local bit edge_while_clock_gated;
  local bit edge_clock_confirmed;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(fdi_receiver_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    edge_while_clock_gated = 0;
    edge_clock_confirmed = 0;
  endfunction

  // "pl_rx_active_req should have a rising edge only when lp_rx_active_sts =
  // 0". This includes the clock in which lp_rx_active_sts falls.
  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    check_handshake("pl_rx_active_req", FdiReceiverRequestRise,
                    FdiReceiverRequestFall, FdiReceiverStatusRise,
                    FdiReceiverStatusFall,
                    past.pl_rx_active_req, now.pl_rx_active_req,
                    past.lp_rx_active_sts, now.lp_rx_active_sts, 0, 1);
    if (now.pl_rx_active_req && !past.pl_rx_active_req)
      `AGENT_CHECK_RULE(FdiReceiverRequestState,
                  may_open_receiver(past.pl_state_sts) ||
                  may_open_receiver(now.pl_state_sts),
                  ("expected to rise in Reset, Retrain or Active, actual %s",
                   status_name(now.pl_state_sts)))
    if (now.pl_state_sts != past.pl_state_sts) check_change(past, now);
    check_edge(past, now);
  endfunction

  // Handshake has to end before the state changes, not in the same clock
  local function void check_change(layer_pins_s past, layer_pins_s now);
    logic [3:0] from = past.pl_state_sts;
    logic [3:0] to = now.pl_state_sts;
    string actual = $sformatf("actual 0b%0b 0b%0b from %s to %s",
                              past.pl_rx_active_req, past.lp_rx_active_sts,
                              status_name(from), status_name(to));
    if (to == StatusActive && !is_active(from))
      `AGENT_CHECK_RULE(FdiReceiverOpenForActive, is_receiver_active(past),
                  ("expected the receiver open before Active, %s", actual))
    if (needs_stall(from, to))
      `AGENT_CHECK_RULE(FdiReceiverClosedForExit, is_receiver_shut(past),
                  ("expected the receiver shut before the exit, %s", actual))

    // Receiver is only "in Active state if pl_state_sts is Reset, Retrain,
    // or Active", so it can't stay open in the new state
    if (may_open_receiver(from) && !is_active(from) &&
        to inside {StatusLinkReset, StatusDisabled})
      `AGENT_CHECK_RULE(FdiReceiverClosedWhenDown, is_receiver_shut(now),
                  ("expected the receiver shut in %s, actual 0b%0b 0b%0b",
                   status_name(to), now.pl_rx_active_req,
                   now.lp_rx_active_sts))
    if (from == StatusLinkError)
      `AGENT_CHECK_RULE(FdiReceiverClosedAfterLinkError, is_receiver_shut(past),
                  ("expected the receiver shut before the exit, %s", actual))
  endfunction

  // pl_rx_active_req is a level, so the clock may be confirmed any time before
  // the next edge
  local function void check_edge(layer_pins_s past, layer_pins_s now);
    bit is_edge = now.pl_rx_active_req != past.pl_rx_active_req;
    if (is_edge && edge_while_clock_gated)
      `AGENT_CHECK_RULE(FdiReceiverClockWithReceiver, edge_clock_confirmed,
                  ("expected the clock handshake with the last edge, %s",
                   "actual none"))
    if (is_edge) begin
      edge_clock_confirmed = 0;
      edge_while_clock_gated = permits_clock_gating(past.pl_state_sts) &&
                       permits_clock_gating(now.pl_state_sts);
    end
    if (now.pl_clk_req && now.lp_clk_ack) edge_clock_confirmed = 1;
  endfunction

  // LinkError has no handshake before it, so data on a separate clock stops
  // later than the state changes
  virtual function void check_receive_clock(layer_pins_s past,
                                            layer_pins_s now);
    bit is_open = is_receiver_active(now) || cfg.has_separate_clocks &&
                  now.pl_state_sts == StatusLinkError;
    if (now.pl_valid)
      `AGENT_CHECK_RULE(FdiReceiverValidToOpenReceiver, is_open,
                  ("expected pl_valid 0 to a shut receiver in %s, actual 1",
                   status_name(now.pl_state_sts)))
    if (now.pl_error)
      `AGENT_CHECK_RULE(FdiReceiverErrorToOpenReceiver, is_open,
                  ("expected pl_error 0 to a shut receiver in %s, actual 1",
                   status_name(now.pl_state_sts)))
  endfunction
endclass
