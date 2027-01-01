typedef enum int {
  LinkStartHasCause,
  LinkStartPassedOn,
  LinkStartPresentLinkRequested
} link_start_rule_e;

// Checks how RDI leaves Reset. "The Adapter should not trigger NOP->Active
// unless it receives this transition from the Protocol Layer or has internally
// decided to bring the Link Up", and "must trigger this on RDI if the Protocol
// Layer has triggered this even if pl_inband_pres = 0". Without a request of
// the Protocol Layer, "observing pl_inband_pres=1 is the trigger for Adapter to
// request Active state"
class link_start_checker extends adapter_checker #(link_start_rule_e);
  `uvm_component_utils(link_start_checker)

  local virtual fdi_if fdi_vif;
  local virtual rdi_if rdi_vif;

  // pl_inband_pres was high on RDI in this Reset
  local timed_condition link_was_shown;

  // Protocol Layer has changed its request from NOP to Active, and no
  // training has begun for it yet
  local timed_condition is_wanted;

  // Same change with FDI in Reset, and the Adapter hasn't requested Active
  // on RDI since
  local bit is_start_owed;

  // Clocks for which only the Adapter delayed each request. Both interfaces are
  // sampled in the same clock, so neither is ahead
  local int unsigned start_clocks;
  local int unsigned present_clocks;
  local int unsigned longest;
  local logic [3:0] past_rdi_status;
  local logic [3:0] past_rdi_request;
  local logic [3:0] past_fdi_request;

  // For the coverage of a start
  local state_status_e rdi_at_start;
  local bit has_link_at_start;

  covergroup starts;
    option.per_instance = 1;
    option.comment = "NOP to Active of the Protocol Layer with FDI in Reset";
    rdi: coverpoint rdi_at_start {
      bins down[] = {StatusReset, StatusLinkReset, StatusDisabled};
    }
    link: coverpoint has_link_at_start;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    link_was_shown = timed_condition::type_id::create("link_was_shown");
    is_wanted = timed_condition::type_id::create("is_wanted");
    starts = new();
  endfunction

  virtual function string rule_name(link_start_rule_e rule);
    return rule.name();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", fdi_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no fdi_if or rdi_if named vif")
  endfunction

  virtual function void restart();
    link_was_shown.restart();
    is_wanted.restart();
    is_start_owed = 0;
    start_clocks = 0;
    present_clocks = 0;
    past_rdi_status = StatusReset;
    past_rdi_request = RequestNop;
    past_fdi_request = RequestNop;
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever @(rdi_vif.monitor_cb)
      if (rdi_vif.reset === 0)
        count_clock(fdi_vif.monitor_cb.pins, rdi_vif.monitor_cb.pins);
  endtask

  protected virtual function void count_clock(layer_pins_s fdi,
                                              layer_pins_s rdi);
    bit asks_now = rdi.lp_state_req === RequestActive;

    // Request that rises together with the change to Reset was for the exit
    // from LinkError
    bit begins_to_ask = asks_now && past_rdi_request === RequestNop &&
                        past_rdi_status === StatusReset;
    bit is_triggered = fdi.lp_state_req === RequestActive &&
                       past_fdi_request === RequestNop;
    past_rdi_status = rdi.pl_state_sts;
    past_rdi_request = rdi.lp_state_req;
    past_fdi_request = fdi.lp_state_req;
    link_was_shown.set(rdi.pl_state_sts === StatusReset &&
                       (link_was_shown.holds() || rdi.pl_inband_pres === 1));
    is_wanted.set(is_triggered ||
                  is_wanted.holds() && !is_link_moving(rdi.pl_state_sts));
    if (rdi.pl_state_sts === StatusReset && begins_to_ask)
      `AGENT_CHECK_RULE(LinkStartHasCause,
                  was_lately(link_was_shown) || was_lately(is_wanted),
                  ("expected pl_inband_pres or a start of FDI, actual %s",
                   "neither"))
    follow_start(fdi, rdi, is_triggered);
    follow_presence(fdi, rdi);
  endfunction

  local function bit is_link_moving(logic [3:0] status);
    return !is_link_down(status) || status == StatusLinkError;
  endfunction

  // Any other request of the Protocol Layer replaces it, and after any change
  // of FDI a new one is needed
  local function void follow_start(layer_pins_s fdi, layer_pins_s rdi,
                                   bit is_triggered);
    if (fdi.pl_state_sts !== StatusReset || is_link_moving(rdi.pl_state_sts) ||
        !(fdi.lp_state_req inside {RequestNop, RequestActive}) ||
        rdi.lp_linkerror !== 0) begin
      is_start_owed = 0;
      start_clocks = 0;
      return;
    end
    if (is_triggered && !is_start_owed) begin
      is_start_owed = 1;
      start_clocks = 0;
      rdi_at_start = state_status_e'(rdi.pl_state_sts);
      has_link_at_start = rdi.pl_inband_pres === 1;
      starts.sample();
      if (rdi_at_start != StatusReset)
        situation_log::note("start_before_reset_of_rdi");
      else if (!has_link_at_start) situation_log::note("start_without_link");
    end
    if (!is_start_owed) return;
    if (rdi.lp_state_req === RequestActive) begin
      if (rdi.pl_state_sts !== StatusReset) return;
      judge(LinkStartPassedOn, start_clocks);
      is_start_owed = 0;
    end else if (!waits_for_others(fdi, rdi)) begin
      start_clocks++;
      if (is_too_long(start_clocks)) begin
        judge(LinkStartPassedOn, start_clocks);
        is_start_owed = 0;
      end
    end
  endfunction

  // While FDI is down RDI stays down as well, until the Protocol Layer requests
  // Active
  local function void follow_presence(layer_pins_s fdi, layer_pins_s rdi);
    if (rdi.pl_state_sts !== StatusReset || rdi.pl_inband_pres !== 1 ||
        fdi.pl_state_sts !== StatusReset || rdi.lp_linkerror !== 0) begin
      present_clocks = 0;
      return;
    end
    if (rdi.lp_state_req === RequestActive) begin
      if (present_clocks != 0)
        judge(LinkStartPresentLinkRequested, present_clocks);
      present_clocks = 0;
    end else if (!waits_for_others(fdi, rdi)) begin
      present_clocks++;
      if (is_too_long(present_clocks)) begin
        judge(LinkStartPresentLinkRequested, present_clocks);
        present_clocks = 0;
      end
    end
  endfunction

  // PHY has another request to answer, or a neighbor hasn't completed a
  // handshake
  local function bit waits_for_others(layer_pins_s fdi, layer_pins_s rdi);
    return rdi.lp_state_req !== RequestNop ||
           rdi.lp_wake_req !== rdi.pl_wake_ack ||
           fdi.pl_rx_active_req !== fdi.lp_rx_active_sts ||
           fdi.pl_clk_req !== fdi.lp_clk_ack;
  endfunction

  // Spec has no time for these, so this limit is ours
  local function bit is_too_long(int unsigned clocks);
    return clocks * cfg.clock_period > cfg.reaction_time();
  endfunction

  local function void judge(link_start_rule_e rule, int unsigned clocks);
    if (clocks > longest) longest = clocks;
    `AGENT_CHECK_RULE(rule, !is_too_long(clocks),
                ("expected a request for Active on RDI within %0t, actual %0d clocks",
                 cfg.reaction_time(), clocks))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("link_starts", $sformatf("the longest took %0d clocks", longest),
              UVM_LOW)
  endfunction
endclass
