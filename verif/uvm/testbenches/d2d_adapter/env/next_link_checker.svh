typedef enum int {
  NextLinkUpAfterOldRequest,
  NextLinkStaysUpAfterOldRequest
} next_link_rule_e;

// Checks the next link after a request without effect. The remote requested an
// exit with RDI down and FDI already in that state. The next link must come up
// in spite of that request and stay up until a new one
class next_link_checker extends adapter_checker #(next_link_rule_e);
  `uvm_component_utils(next_link_checker)

  adapter_message_checker message_checker;

  // Such a request arrived, and no exit was requested since
  local bit is_watching;
  local bit is_up;

  // Clocks for which only the Adapter delayed the next link. After each stall
  // of the PHY the Adapter has to stop its words again, which takes a few
  // clocks of the data clock, so the count restarts
  local int unsigned owed_clocks;

  // After lp_stallack has fallen the PHY may still leave Active, and only its
  // first pl_trdy after the stall shows that it stays. The PHY has no time
  // limit for that. A later pause of pl_trdy isn't such a wait
  local bit phy_is_undecided;
  local bit waited_for_ready;
  local int unsigned waits_for_ready;
  local logic [3:0] rdi_request;

  // Run may lose each of these links before the end of the time, or the PHY
  // may restart the time until the end. Such a run doesn't judge the rule
  local int unsigned old_requests;
  local int unsigned verdicts;
  local virtual fdi_if fdi_vif;
  local virtual rdi_if rdi_vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(next_link_rule_e rule);
    return rule.name();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no rdi_if named vif")
  endfunction

  virtual function void restart();
    is_watching = 0;
    is_up = 0;
    owed_clocks = 0;
    phy_is_undecided = 0;
  endfunction

  // For a fault that repeats the old request
  function bit waits_for_next_link();
    return is_watching;
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (packet.direction != SidebandDirectionFromRemote || packet.is_stall()) return;
    case (packet.message)
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: hear(StatusLinkReset);
      SidebandMsgLinkMgmtAdapter0ReqDisable:   hear(StatusDisabled);
      default:                                 ;
    endcase
  endfunction

  // Another request may arrive before the next link is up. The Adapter still
  // has to bring up that link, whether FDI follows the request or not
  local function void hear(state_status_e target);
    if (is_watching && !is_up && link.is_between_links()) return;
    restart();
    is_watching = link.has_nothing_to_follow(target);
    old_requests += is_watching;
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever @(fdi_vif.monitor_cb) count_clock();
  endtask

  // Limit is ours, as the spec has no time for a single step. A message may
  // wait behind others for as long as any answer in this run, whose limit is
  // some 128 clocks instead of the 8 ms of the spec
  local function void count_clock();
    if (rdi_vif.monitor_cb.pins.pl_stallreq === 1) begin
      owed_clocks = 0;
      phy_is_undecided = link.rdi == StatusActive;
    end
    if (!is_watching || is_up || fdi_vif.monitor_cb.pins.pl_stallreq !== 0 ||
        !message_checker.owes_step_to_active(rdi_request)) return;
    if (phy_holds_link()) begin
      waited_for_ready |= rdi_vif.monitor_cb.pins.lp_stallack === 0;
      return;
    end
    owed_clocks++;
    if (owed_clocks * cfg.clock_period > cfg.answer_limit) judge_way_up(0);
  endfunction

  // Adapter has stopped for the stall, and only the PHY decides whether RDI
  // continues
  local function bit phy_holds_link();
    return phy_is_undecided && rdi_vif.monitor_cb.pins.pl_stallreq === 0 &&
           rdi_vif.monitor_cb.pins.lp_stallack === 0 ||
           rdi_vif.monitor_cb.pins.pl_stallreq === 1 &&
           rdi_vif.monitor_cb.pins.lp_stallack === 1;
  endfunction

  local function void judge_way_up(bit came_up);
    verdicts++;
    `AGENT_CHECK_RULE(NextLinkUpAfterOldRequest, came_up,
                ("expected FDI in Active within %0t of the Adapter, %s %0d",
                 cfg.answer_limit, "actual clocks", owed_clocks))
    if (came_up) situation_log::note("next_link_up_past_old_request");
    else restart();
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (!is_watching) return;

    // From these states the Active entry starts again
    if (link.fdi inside {StatusLinkReset, StatusDisabled, StatusLinkError})
      owed_clocks = 0;
    if (is_active(link.fdi) && !is_up) begin
      judge_way_up(1);
      is_up = is_watching;
    end else if (is_up && link.fdi inside {StatusLinkReset, StatusDisabled})
      judge_stay(is_active(link.rdi) && !protocol_layer_asks());
    else if (is_up && link.fdi == StatusLinkError) restart();
  endfunction

  // Protocol Layer may have changed its request during the Active entry
  local function bit protocol_layer_asks();
    return link.fdi_request inside {RequestLinkReset, RequestDisabled};
  endfunction

  local function void judge_stay(bit left_alone);
    `AGENT_CHECK_RULE(NextLinkStaysUpAfterOldRequest, !left_alone,
                ("expected FDI up until a new request, actual %s",
                 status_name(link.fdi)))
    if (!left_alone) situation_log::note("next_link_stays_past_old_request");
    restart();
  endfunction

  virtual function void note_rdi_event(layer_event item);
    rdi_request = item.now.lp_state_req;
    if (item.kind != LayerEventLinkResumed || !phy_is_undecided) return;
    phy_is_undecided = 0;
    waits_for_ready += waited_for_ready;
    waited_for_ready = 0;
  endfunction

  // The Protocol Layer requests an exit, or RDI goes down on its own
  virtual function void note_fdi_event(layer_event item);
    if (is_up && protocol_layer_asks()) judge_stay(0);
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    phy_is_undecided = 0;
    if (is_up && is_link_down(link.rdi)) judge_stay(0);
    else if (!is_up && is_link_down(link.rdi)) owed_clocks = 0;
  endfunction

  protected virtual function void check_end();
    if (is_up) judge_stay(0);
    if (old_requests != 0 && verdicts == 0)
      situation_log::note("next_link_never_judged");
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("rule_excused", $sformatf(
        "%s excused %0d", rule_id(NextLinkUpAfterOldRequest),
        waits_for_ready), UVM_LOW)
  endfunction
endclass
