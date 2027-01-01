typedef enum int {
  TimeoutReportHasCause,
  TimeoutReportGiven,
  TimeoutReportOvertakenActiveNotTimed,
  TimeoutReportLinkErrorToldAfterActive
} timeout_report_rule_e;

// Checks the report of a handshake timeout, which software reads in the PHY's
// error log. A report requires an own request that has been open for the whole
// time, or an Adapter with a pending response on RDI
class timeout_report_checker extends
    protocol_rule_checker #(timeout_report_rule_e);
  uvm_analysis_imp_timeout #(sideband_packet, timeout_report_checker)
      packet_imp;
  virtual phy_control_if phy_control_vif;
  virtual sideband_parallel_if given_vif;
  realtime clock_period = 1ns;

  layer_link_status link;
  phy_moment_collector moments;

  // Set by a test whose Adapter omits its responses
  bit has_silent_adapter;

  protected realtime last_report = -1s;

  // Start time of the wait of each request. A Stall restarts it
  local realtime waiting_since[sideband_msg_e];

  // Request that the last response belongs to. A response in the clock of
  // the time limit may count as late or in time, as a timeout may last slightly
  // longer than its setting
  local sideband_msg_e answered_request;
  protected realtime answered_since;
  realtime answered_at = -1s;

  // Number of timeouts that occurred in the clock of the response
  int unsigned answers_at_timeout;

  // Our open Req.Active, and the time since the remote requests LinkReset or
  // Disabled in place of a response, or since RDI is in that state. Rsp.Active
  // would mean that the remote is ready for Active, so a compliant remote may
  // never send it
  localparam realtime NEVER = -1;
  local realtime active_since = NEVER;
  local realtime overtaken_at = NEVER;

  // Remote has requested one of the two, which also applies to a later
  // Req.Active
  local bit remote_wants_down;
  local logic [3:0] status_before;
  local bit is_overdue;
  local bit is_judged;

  // With RDI in LinkError our Req.LinkError waits until an open Req.Active has
  // ended, by its response or its time limit. After that the block has a few
  // clocks in which the sideband is free. The spec requires the request only
  // from Active and Retrain. In the other states no link is up, and the remote
  // detects the end when the training enters TRAINERROR
  localparam int unsigned TELLING_CLOCKS = 8;
  local bit owes_linkerror;
  local realtime owed_since;
  local logic [3:0] failed_from;
  local int unsigned clocks_owed;
  local bit was_offered;

  // Time since the remote's own request for LinkError. Our Req.Active may leave
  // together with that request or directly after it, and then no request is
  // due. The request counts only for the LinkError that it causes, and it is
  // discarded if none follows
  local realtime told_at = NEVER;
  local int unsigned times_told;

  // Clocks between the message on the sideband and the timer of the block
  localparam int unsigned CROSSING_CLOCKS = 4;

  `uvm_component_utils(timeout_report_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_control_if)::get(this, "", "vif", phy_control_vif))
      `uvm_fatal("no_interface", "no phy_control_if named vif")
    if (!uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "given_vif", given_vif))
      `uvm_fatal("no_interface", "no sideband_parallel_if named given_vif")
  endfunction

  virtual function string rule_name(timeout_report_rule_e rule);
    return rule.name();
  endfunction

  virtual task run_phase(uvm_phase phase);
    bit was_reported;
    forever begin
      @(phy_control_vif.driver_cb);
      moments.settle();
      watch_linkerror();
      watch_overtaken(phy_control_vif.driver_cb.handshake_times_out === 1 && !was_reported);
      if (phy_control_vif.driver_cb.reset !== 0 || link.status == StatusReset)
        waiting_since.delete();
      else if (phy_control_vif.driver_cb.handshake_times_out === 1 && !was_reported)
        note_report();
      was_reported = phy_control_vif.driver_cb.handshake_times_out === 1;
    end
  endtask

  protected virtual function void note_report();
    last_report = $realtime;
    `AGENT_CHECK_RULE(TimeoutReportHasCause, has_cause(),
                ("expected a handshake open for %0d clocks, actual none",
                 phy_control_vif.handshake_timeout))
  endfunction

  local function void watch_overtaken(bit is_reported);
    realtime crossing = CROSSING_CLOCKS * clock_period;
    realtime over_at = active_since + phy_control_vif.handshake_timeout * clock_period;
    if (phy_control_vif.driver_cb.reset !== 0 || phy_control_vif.sideband_is_down ||
        link.status == StatusLinkError ||
        link.status == StatusReset && status_before != StatusReset) begin
      forget_active();
      remote_wants_down = 0;
    end
    status_before = link.status;
    if (active_since != NEVER && overtaken_at == NEVER &&
        (remote_wants_down ||
         link.status inside {StatusLinkReset, StatusDisabled}))
      overtaken_at = $realtime;
    if (active_since == NEVER || overtaken_at == NEVER ||
        phy_control_vif.handshake_timeout == 0 || has_silent_adapter) return;

    // Time limit may have passed before the block sampled the request
    if (overtaken_at > over_at - crossing) return;
    if (is_reported && !has_cause(SidebandMsgLinkMgmtRdiReqActive)) begin
      judge_overtaken(1);
      forget_active();
      return;
    end
    if (!is_overdue && $realtime >= over_at) begin
      is_overdue = 1;
      situation_log::note({"active_overdue_in_", status_name(link.status)});
    end
    if (is_judged || $realtime < over_at + crossing) return;
    is_judged = 1;
    judge_overtaken(0);
  endfunction

  local function void watch_linkerror();
    bit is_offered = offers_linkerror();
    if (link.status == StatusLinkError && status_before != StatusLinkError &&
        active_since != NEVER && !is_offered && !was_offered) begin
      failed_from = status_before;
      owes_linkerror = failed_from inside {
          StatusActive, StatusActivePmnak, StatusRetrain};
      if (owes_linkerror && told_at != NEVER) begin
        owes_linkerror = 0;
        times_told++;
      end
      owed_since = active_since;
      clocks_owed = 0;
      situation_log::note({"active_open_in_link_error_from_",
                           status_name(failed_from)});
    end
    was_offered = is_offered;
    if (phy_control_vif.driver_cb.reset !== 0 || phy_control_vif.sideband_is_down ||
        link.status != StatusLinkError &&
        (status_before == StatusLinkError ||
         $realtime - told_at > CROSSING_CLOCKS * clock_period))
      told_at = NEVER;
    if (phy_control_vif.driver_cb.reset !== 0 || phy_control_vif.sideband_is_down ||
        link.status != StatusLinkError) owes_linkerror = 0;
    if (!owes_linkerror) return;
    if (!is_offered) begin
      if (given_vif.monitor_cb.valid === 1 || !is_active_over()) return;
      clocks_owed++;
      if (clocks_owed <= TELLING_CLOCKS) return;
    end
    owes_linkerror = 0;
    judge_telling(is_offered);
  endfunction

  // Disabled timeout never ends the wait
  local function bit is_active_over();
    if (owed_since == NEVER) return 1;
    return phy_control_vif.handshake_timeout != 0 &&
           $realtime >= owed_since + phy_control_vif.handshake_timeout * clock_period;
  endfunction

  protected virtual function void judge_telling(bit is_offered);
    `AGENT_CHECK_RULE(TimeoutReportLinkErrorToldAfterActive, is_offered,
                ("expected Req.LinkError within %0d clocks of the end of %s %s",
                 TELLING_CLOCKS, "Req.Active, actual nothing, LinkError from",
                 status_name(failed_from)))
  endfunction

  local function bit offers_linkerror();
    sideband_packet packet;
    if (given_vif.monitor_cb.valid !== 1) return 0;
    packet = sideband_packet::type_id::create("packet");
    packet.unpack_bits(given_vif.monitor_cb.packet[63:0], 0);
    return packet.message == SidebandMsgLinkMgmtRdiReqLinkError;
  endfunction

  local function void forget_active();
    active_since = NEVER;
    overtaken_at = NEVER;
    is_overdue = 0;
    is_judged = 0;
  endfunction

  protected virtual function void judge_overtaken(bit is_reported);
    `AGENT_CHECK_RULE(TimeoutReportOvertakenActiveNotTimed, !is_reported,
                ("expected no timeout of Req.Active, as the remote %s, %s",
                 "has requested LinkReset or Disabled", "actual one"))
  endfunction

  local function void follow_active(sideband_packet packet);
    if (packet.has_undefined_info()) return;
    case (packet.message)
      SidebandMsgLinkMgmtRdiReqActive:
        if (packet.direction == SidebandDirectionToRemote) begin
          forget_active();
          active_since = $realtime;
        end
      SidebandMsgLinkMgmtRdiRspActive:
        if (packet.direction == SidebandDirectionFromRemote) begin
          if (packet.is_stall()) begin
            note_stall();
            return;
          end
          owed_since = NEVER;
          if (overtaken_at != NEVER && !is_overdue)
            situation_log::note("late_answer_to_active");
          forget_active();
        end
      SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable:
        if (packet.direction == SidebandDirectionFromRemote) begin
          remote_wants_down = 1;
          if (active_since != NEVER && overtaken_at == NEVER)
            overtaken_at = $realtime;
        end
      SidebandMsgLinkMgmtRdiReqLinkError: begin
        // Remote has requested LinkError itself, so our request isn't
        // required
        told_at = $realtime;
        owes_linkerror = 0;
        forget_active();
        remote_wants_down = 0;
      end
      default: ;
    endcase
  endfunction

  // Overtaken request ends at its time limit, and a later Stall can't
  // restart it
  local function void note_stall();
    if (is_overdue) begin
      situation_log::note("stall_after_the_time");
      return;
    end
    if (active_since != NEVER) active_since = $realtime;
    if (owes_linkerror && owed_since != NEVER && !is_active_over())
      owed_since = $realtime;
  endfunction

  // 1 if a request other than the given one has been open for the whole time.
  // The report is visible one clock after it started
  local function bit has_cause(
      sideband_msg_e besides = SidebandMsgUndefined);
    realtime needed = (phy_control_vif.handshake_timeout + 1) * clock_period;
    if (has_silent_adapter) return 1;
    foreach (waiting_since[request])
      if (request != besides &&
          $realtime - waiting_since[request] >= needed) return 1;
    if (answered_at != $realtime || answered_request == besides ||
        $realtime - answered_since < needed) return 0;
    answers_at_timeout++;
    situation_log::note("answer_at_the_timeout");
    return 1;
  endfunction

  local function void end_wait(sideband_msg_e request);
    answered_request = request;
    answered_since = waiting_since[request];
    answered_at = $realtime;
    waiting_since.delete(request);
  endfunction

  virtual function void write_timeout(sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    follow_active(packet);
    if (packet.direction == SidebandDirectionToRemote) begin
      if (messages.is_link_management_request(packet.message))
        waiting_since[packet.message] = $realtime;
      return;
    end
    if (packet.has_undefined_info()) return;
    foreach (waiting_since[request])
      if (messages.answers(packet.message, request)) begin
        if (packet.is_stall()) waiting_since[request] = $realtime;
        else end_wait(request);
        return;
      end
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("told", $sformatf("%0d times only %s", times_told,
              "the remote's own request made ours for LinkError unnecessary"), UVM_LOW)
  endfunction

  // Called by a test that causes the timeout of a request
  virtual function void judge_timeout(realtime since);
    `AGENT_CHECK_RULE(TimeoutReportGiven, last_report >= since,
                ("expected a report of the timeout to the PHY, actual nothing"))
  endfunction
endclass
