typedef enum int {
  ExitAnswerLinkResetAnsweredInTime,
  ExitAnswerDisableAnsweredInTime
} exit_answer_rule_e;

// Checks the time of our answer to a request for LinkReset or Disabled. "All
// sideband requests that expect a response have an 8ms timeout", so our answer
// has to arrive before a remote with exactly that timeout gives up. Only clocks
// count in which the Adapter isn't waiting for another agent
class exit_answer_checker extends adapter_checker #(exit_answer_rule_e);
  `uvm_component_utils(exit_answer_checker)

  layer_link_status rdi_link;
  local virtual fdi_if fdi_vif;
  local virtual rdi_if rdi_vif;

  // Indexed by the state that the remote requested
  local realtime owed_for[state_status_e];

  // Requested during a training. Our time begins with RDI in Active, and
  // sideband_link_response_in_time checks the whole wait
  local bit waits_for_link[state_status_e];
  local realtime longest;
  local int unsigned overdue;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(exit_answer_rule_e rule);
    return rule.name();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", fdi_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no fdi_if or rdi_if named vif")
  endfunction

  virtual function void restart();
    owed_for.delete();
    waits_for_link.delete();
  endfunction

  // Remote's time begins as its request leaves and ends as our answer
  // arrives. The wire delay is about 160 ns of the 8 ms, which is less than a
  // clock of the shortened time in a run
  function realtime limit();
    return cfg.answer_limit - cfg.clock_period;
  endfunction

  function bit is_owed(state_status_e target);
    return owed_for.exists(target);
  endfunction

  // For a fault that releases an answer only after the limit
  function bit is_overdue(state_status_e target);
    return is_owed(target) && owed_for[target] > limit();
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (packet.is_stall()) return;
    case (packet.message)
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: owe(packet, StatusLinkReset);
      SidebandMsgLinkMgmtAdapter0ReqDisable:   owe(packet, StatusDisabled);
      SidebandMsgLinkMgmtAdapter0RspLinkReset: settle(StatusLinkReset);
      SidebandMsgLinkMgmtAdapter0RspDisable:   settle(StatusDisabled);
      default:                                 ;
    endcase
  endfunction

  local function void owe(sideband_packet packet, state_status_e target);
    if (packet.direction != SidebandDirectionFromRemote ||
        link.was_lost(packet) || is_owed(target)) return;
    if (!is_link_down(link.rdi))
      owed_for[target] = $realtime - packet.start_time;

    // In any other state the request belongs to the old link, which FDI has
    // followed
    else if (link.rdi == StatusReset && link.has_new_link())
      waits_for_link[target] = 1;
  endfunction

  local function void settle(state_status_e target);
    if (is_owed(target) && !is_overdue(target)) judge(target);
    owed_for.delete(target);
    waits_for_link.delete(target);
  endfunction

  local function void judge(state_status_e target);
    realtime waited = owed_for[target];
    if (waited > longest) longest = waited;
    if (target == StatusDisabled)
      `AGENT_CHECK_RULE(ExitAnswerDisableAnsweredInTime, waited <= limit(),
                  ("expected {Rsp.Disable} within %0t, actual %0t", limit(),
                   waited))
    else
      `AGENT_CHECK_RULE(ExitAnswerLinkResetAnsweredInTime, waited <= limit(),
                  ("expected {Rsp.LinkReset} within %0t, actual %0t", limit(),
                   waited))
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever @(fdi_vif.monitor_cb) if (!waits_for_others()) count_clock();
  endtask

  // Reported at once, as the link or the run may end before an answer. Each
  // request is reported once
  local function void count_clock();
    foreach (owed_for[target]) begin
      bit was_overdue = is_overdue(target);
      owed_for[target] += cfg.clock_period;
      if (is_overdue(target) && !was_overdue) begin
        overdue++;
        judge(target);
      end
    end
  endfunction

  // Adapter waits for a handshake that it began, or a message waits for a
  // credit
  local function bit waits_for_others();
    return fdi_vif.monitor_cb.pins.pl_stallreq !=
           fdi_vif.monitor_cb.pins.lp_stallack ||
           fdi_vif.monitor_cb.pins.pl_rx_active_req !=
           fdi_vif.monitor_cb.pins.lp_rx_active_sts ||
           fdi_vif.monitor_cb.pins.pl_clk_req !=
           fdi_vif.monitor_cb.pins.lp_clk_ack ||
           rdi_vif.monitor_cb.pins.lp_wake_req !=
           rdi_vif.monitor_cb.pins.pl_wake_ack ||
           rdi_link.credits_owed >= cfg.m_rdi_agent_cfg.lower_config_credits;
  endfunction

  // Without a link the answer isn't needed any more
  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (is_link_down(link.rdi)) begin
      restart();
      return;
    end
    foreach (waits_for_link[target]) owed_for[target] = 0;
    waits_for_link.delete();
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (item.kind == LayerEventLinkErrorRaised) restart();

    // Training may also end without a link
    if (item.kind == LayerEventTrainingChanged && !link.has_link)
      waits_for_link.delete();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("exit_answers",
              $sformatf("the longest took %0t, limit %0t, %0d open until then",
                        longest, limit(), overdue), UVM_LOW)
  endfunction
endclass
