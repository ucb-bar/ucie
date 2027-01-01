typedef enum int {
  TrainingPinPassedOn,
  TrainingPinHasCause
} training_pin_rule_e;

// Checks the Adapter's "indication to Protocol Layer that the Link is doing
// training or retraining". It has to follow the pin of the PHY and an Adapter
// that "has not moved to Active yet". The check samples RDI with the clock of
// FDI. A link that is down and doesn't train may show either value
class training_pin_checker extends layer_pin_checker #(training_pin_rule_e);
  layer_link_status rdi_link;

  // Clocks that the pin may lag behind its cause
  int unsigned clocks_behind;

  local int unsigned missing_for;
  local int unsigned extra_for;

  // One evaluation for each period in which the pin has to be high or low
  local bit was_up_judged;
  local bit was_down_judged;

  `uvm_component_utils(training_pin_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(training_pin_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    missing_for = 0;
    extra_for = 0;
    was_up_judged = 0;
    was_down_judged = 0;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    if (rdi_link.in_reset) return;
    judge_up(now);
    judge_down(now);
  endfunction

  // RDI is back in Active, but FDI hasn't followed yet
  local function bit is_not_active_yet(layer_pins_s now);
    return now.pl_state_sts === StatusRetrain ||
           now.pl_state_sts === StatusReset && is_active(rdi_link.status) &&
           rdi_link.is_present;
  endfunction

  // If the Protocol Layer may have no clock, the pin may wait for it, but only
  // once the clock is requested
  local function bit waits_for_clock(layer_pins_s now);
    return permits_clock_gating(now.pl_state_sts) &&
           now.pl_clk_req === 1 && now.lp_clk_ack !== 1;
  endfunction

  local function void judge_up(layer_pins_s now);
    if (!rdi_link.is_training && !is_not_active_yet(now)) begin
      missing_for = 0;
      was_up_judged = 0;
      return;
    end
    if (now.pl_phyinrecenter === 1) missing_for = 0;
    else if (!waits_for_clock(now)) missing_for++;
    if (was_up_judged && missing_for <= clocks_behind) return;
    if (now.pl_phyinrecenter !== 1 && missing_for <= clocks_behind) return;
    was_up_judged = 1;
    `AGENT_CHECK_RULE(TrainingPinPassedOn, now.pl_phyinrecenter === 1,
                ("expected pl_phyinrecenter 1 with RDI in %s and 0b%0b there, %s",
                 status_name(rdi_link.status), rdi_link.is_training,
                 {"actual 0 in ", status_name(now.pl_state_sts)}))
    missing_for = 0;
  endfunction

  local function void judge_down(layer_pins_s now);
    if (rdi_link.is_training || !is_active(now.pl_state_sts)) begin
      extra_for = 0;
      was_down_judged = 0;
      return;
    end
    if (now.pl_phyinrecenter === 0) extra_for = 0;
    else extra_for++;
    if (now.pl_phyinrecenter === 0 ? was_down_judged
                                   : extra_for <= clocks_behind) return;
    was_down_judged = 1;
    `AGENT_CHECK_RULE(TrainingPinHasCause, now.pl_phyinrecenter === 0,
                ("expected pl_phyinrecenter 0 in Active, actual 0b%0b with %s",
                 now.pl_phyinrecenter, "0 on RDI"))
    extra_for = 0;
  endfunction
endclass
