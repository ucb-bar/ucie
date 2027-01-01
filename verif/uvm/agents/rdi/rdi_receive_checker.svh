typedef enum int {
  RdiReceiveValidOnlyInActive,
  RdiReceiveErrorOnlyInActive,
  RdiReceiveNoDataAfterErrorUntilRetrain,
  RdiReceivePresenceHeldWhileLinkUp,
  RdiReceivePresenceRisesDuringTraining,
  RdiReceivePresenceFallsBetweenLinks
} rdi_receive_rule_e;

// Checks the receive data, error and presence pins of RDI. FDI has separate
// rules because its receiver opens with a handshake.
class rdi_receive_checker extends layer_pin_checker #(rdi_receive_rule_e);
  `uvm_component_utils(rdi_receive_checker)

  local bit has_open_error;
  local bit has_retrained;
  local bit presence_has_fallen;

  // pl_inband_pres has not been low since the last time the link was up
  local bit presence_held_since_link_up;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(rdi_receive_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    has_open_error = 0;
    presence_has_fallen = 0;
    presence_held_since_link_up = 0;
  endfunction

  // pl_state_sts may change some cycles after pl_inband_pres falls
  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    if (past.pl_inband_pres && !now.pl_inband_pres) presence_has_fallen = 1;
    follow_retrain(now.pl_state_sts);

    // With pl_inband_pres and pl_phyinrecenter both low, the Adapter concludes
    // that no link is being trained
    if (!past.pl_inband_pres && now.pl_inband_pres)
      `AGENT_CHECK_RULE(RdiReceivePresenceRisesDuringTraining, past.pl_phyinrecenter,
                  ("expected pl_phyinrecenter 1 until pl_inband_pres rises, %s",
                   "actual 0"))

    // Link can go down before it reaches Active
    if (!now.pl_inband_pres) presence_held_since_link_up = 0;
    else if (now.pl_state_sts != StatusReset &&
             is_link_down(now.pl_state_sts)) presence_held_since_link_up = 1;
    if (past.pl_state_sts == now.pl_state_sts) return;
    if (past.pl_state_sts == StatusReset && is_active(now.pl_state_sts))
      check_new_link();
    if (presence_has_fallen)
      `AGENT_CHECK_RULE(RdiReceivePresenceHeldWhileLinkUp, is_link_down(past.pl_state_sts) ||
                  is_link_down(now.pl_state_sts),
                  ("expected link down after pl_inband_pres fell, actual %s",
                   status_name(now.pl_state_sts)))
    presence_has_fallen = 0;
  endfunction

  // "once asserted, pl_inband_pres remains asserted during the lifetime of Link
  // operation", so a second link needs a second rising edge
  local function void check_new_link();
    `AGENT_CHECK_RULE(RdiReceivePresenceFallsBetweenLinks, !presence_held_since_link_up,
                ("expected pl_inband_pres 0 while down, actual 1 throughout"))
    presence_held_since_link_up = 1;
  endfunction

  virtual function void check_receive_clock(layer_pins_s past,
                                            layer_pins_s now);

    // LinkError has no handshake before it, so data on a separate clock stops
    // later than the state changes
    bit is_open = is_active(now.pl_state_sts) || cfg.has_separate_clocks &&
                  now.pl_state_sts == StatusLinkError;
    if (now.pl_valid)
      `AGENT_CHECK_RULE(RdiReceiveValidOnlyInActive, is_open,
                  ("expected pl_valid 0 in %s, actual 1",
                   status_name(now.pl_state_sts)))
    if (now.pl_error) begin
      `AGENT_CHECK_RULE(RdiReceiveErrorOnlyInActive, is_open,
                  ("expected pl_error 0 in %s, actual 1",
                   status_name(now.pl_state_sts)))
      if (is_active(now.pl_state_sts)) begin
        has_open_error = 1;
        has_retrained = 0;
      end
    end else if (has_open_error)
      `AGENT_CHECK_RULE(RdiReceiveNoDataAfterErrorUntilRetrain, !now.pl_valid || has_retrained &&
                  is_active(now.pl_state_sts),
                  ("expected pl_valid 0 until the link retrained, actual 1"))
  endfunction

  // Data clock may be gated during the whole Retrain
  local function void follow_retrain(logic [3:0] status);
    if (status == StatusRetrain) has_retrained = 1;
    if (is_link_down(status) || has_retrained && is_active(status))
      has_open_error = 0;
  endfunction
endclass
