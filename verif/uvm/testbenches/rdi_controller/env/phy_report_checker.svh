typedef enum int {
  PhyReportConfigPassesWithClock,
  PhyReportConfigGetsClock,
  PhyReportConfigKeepsClock,
  PhyReportAwakeAdapterHasClock,
  PhyReportLinkErrorRequestShown,
  PhyReportShownLinkErrorWasRequested,
  PhyReportRemoteFailureNamed,
  PhyReportOwnFailureNamed,
  PhyReportStallInLinkErrorDrains,
  PhyReportDrainHasStall,
  PhyReportLiveTimeoutEndsLink,
  PhyReportMissedEdgeTold,
  PhyReportToldEdgeWasMissed,
  PhyReportMissedEdgeEndsLink,
  PhyReportStallTold,
  PhyReportToldStallWasOne,
  PhyReportDropWithLinkError,
  PhyReportDropUntilActive,
  PhyReportNoDropAtExit
} phy_report_rule_e;

typedef struct {
  logic [3:0] status;
  bit         stall_waits;
  bit         is_awake;
  bit         has_clock;
  bit         config_waits;
  bit         clocks_ungated;
  bit         config_may_pass;
  bit         remote_asks_linkerror;
  bit         is_stalled;
  bit         linkerror_request_seen;
  bit         only_remote_failed;
  bit         live_timeout;
  bit         drains_adapter;
  bit         failed_itself;
  bit         may_have_failed;
  bit         owes_answer;
  bit [1:0]   owed_edges;
  bit         edge_is_missed;
  bit         stall_told;
  bit         message_comes;
  bit         stall_comes;
  bit         receiver_drops;
  bit         receiver_holds;
} phy_report_s;

// Checks the outputs of the block to the rest of the PHY that have no RDI pins.
// The PHY uses them to forward sideband traffic, write its error log and move
// the last data
class phy_report_checker extends protocol_rule_checker #(phy_report_rule_e);
  virtual phy_control_if phy_control_vif;
  virtual rdi_if rdi_vif;
  virtual sideband_parallel_if from_remote_vif;
  uvm_analysis_imp_message #(sideband_packet, phy_report_checker) message_imp;
  phy_moment_collector moments;

  // Clocks from an event to the registers of the block
  localparam int unsigned SETTLED_CLOCKS = 2;

  // Block first informs the remote and gives a stalled Adapter time to
  // respond. The spec gives no limit for this. The value is about twice the
  // time of both
  localparam int unsigned LINKERROR_CLOCKS = 256;

  // Clocks between a missing response on RDI and the timer of the block
  localparam int unsigned CROSSING_CLOCKS = 4;

  local phy_report_s past;

  // Number of clocks in which the traffic could have passed, in which RDI has
  // been in LinkError with the same causes, and in which a stall has waited
  // there
  local int unsigned clocks_ready;
  local int unsigned clocks_failed;
  local int unsigned clocks_stalled;

  // Since RDI last left LinkError
  local bit has_own_cause;
  local bit has_unsure_cause;
  local bit has_remote_asked;

  // Number of clocks for which the Adapter's response has been pending
  local int unsigned clocks_unanswered;

  // Adapter responds to each edge of `pl_clk_req` and `pl_stallreq`. Per
  // signal, the clocks for which that response has been pending, and whether
  // the block reported it
  local int unsigned clocks_owed[2];
  local int unsigned clocks_since[2];
  local bit was_told[2];
  local int unsigned clocks_after_miss;
  local bit miss_is_open;

  // Requests of the block without a response. The block may drop those from
  // before a state change or a failure, so either behavior is allowed for them
  local bit is_open[sideband_msg_e];
  local bit is_surely_open[sideband_msg_e];

  // Since RDI was last in LinkError, or since it reached Active
  local bit linkerror_is_due;
  local bit linkerror_may_come;
  local bit is_after_reset;

  local int unsigned clocks_after_timeout;
  local bit timeout_is_open;
  local sideband_packet arriving;

  `uvm_component_utils(phy_report_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    message_imp = new("message_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_control_if)::get(this, "", "vif", phy_control_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "rdi_vif", rdi_vif) ||
        !uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "from_remote_vif", from_remote_vif))
      `uvm_fatal("no_interface", "an interface is missing")
    arriving = sideband_packet::type_id::create("arriving");
  endfunction

  virtual function string rule_name(phy_report_rule_e rule);
    return rule.name();
  endfunction

  virtual task run_phase(uvm_phase phase);
    start_over();
    forever begin
      @(phy_control_vif.monitor_cb);
      moments.settle();
      if (phy_control_vif.monitor_cb.reset !== 0) start_over();
      else check_clock(look());
    end
  endtask

  local function void start_over();
    past = '{default: 0};
    clocks_ready = 0;
    clocks_failed = 0;
    clocks_stalled = 0;
    has_own_cause = 0;
    has_unsure_cause = 0;
    has_remote_asked = 0;
    clocks_unanswered = 0;
    timeout_is_open = 0;
    clocks_owed = '{default: 0};
    clocks_since = '{default: 0};
    was_told = '{default: 0};
    miss_is_open = 0;
    is_open.delete();
    is_surely_open.delete();
    linkerror_is_due = 0;
    linkerror_may_come = 0;
    is_after_reset = 1;
  endfunction

  protected virtual function phy_report_s look();
    phy_report_s now;
    now.status = rdi_vif.monitor_cb.pins.pl_state_sts;
    now.stall_waits = rdi_vif.monitor_cb.pins.pl_stallreq === 1 &&
                      rdi_vif.monitor_cb.pins.lp_stallack === 0;
    now.is_awake = rdi_vif.monitor_cb.pins.lp_wake_req === 1 &&
                   rdi_vif.monitor_cb.pins.pl_wake_ack === 1;
    now.has_clock = phy_control_vif.monitor_cb.clock_requested === 1 &&
                    phy_control_vif.monitor_cb.clock_acknowledged === 1;
    now.config_waits = phy_control_vif.monitor_cb.config_traffic_waiting === 1;
    now.clocks_ungated = phy_control_vif.monitor_cb.clocks_ungated === 1;
    now.config_may_pass = phy_control_vif.monitor_cb.config_may_pass === 1;
    now.linkerror_request_seen = phy_control_vif.monitor_cb.linkerror_request_seen === 1;
    now.only_remote_failed = phy_control_vif.monitor_cb.only_remote_failed === 1;
    now.live_timeout = phy_control_vif.monitor_cb.live_timeout === 1;
    now.drains_adapter = phy_control_vif.monitor_cb.drains_adapter === 1;
    now.failed_itself = rdi_vif.monitor_cb.pins.lp_linkerror === 1 ||
                        phy_control_vif.monitor_cb.link_error_asked === 1 ||
                        phy_control_vif.monitor_cb.handshake_times_out === 1 ||
                        now.live_timeout;
    now.owes_answer = now.stall_waits ||
                      phy_control_vif.monitor_cb.clock_requested === 1 &&
                      phy_control_vif.monitor_cb.clock_acknowledged === 0;
    now.is_stalled = rdi_vif.monitor_cb.pins.pl_stallreq !== 0;
    now.owed_edges[0] = phy_control_vif.monitor_cb.clock_requested !=
                        phy_control_vif.monitor_cb.clock_acknowledged;
    now.owed_edges[1] = rdi_vif.monitor_cb.pins.pl_stallreq !=
                        rdi_vif.monitor_cb.pins.lp_stallack;
    now.edge_is_missed = phy_control_vif.monitor_cb.adapter_timeout === 1;
    now.stall_told = phy_control_vif.monitor_cb.stall_told === 1;
    now.may_have_failed = phy_control_vif.monitor_cb.training_timeout === 1;
    now.receiver_drops = phy_control_vif.monitor_cb.receiver_drops === 1;
    now.receiver_holds = phy_control_vif.monitor_cb.receiver_holds === 1;
    if (from_remote_vif.monitor_cb.valid === 1) begin
      arriving.unpack_bits(from_remote_vif.monitor_cb.packet[63:0],
                           from_remote_vif.monitor_cb.packet[127:64]);
      now.message_comes = from_remote_vif.monitor_cb.ready === 1;
      now.stall_comes = now.message_comes && arriving.is_stall();
      now.remote_asks_linkerror =
          arriving.message == SidebandMsgLinkMgmtRdiReqLinkError;
    end
    return now;
  endfunction

  local function void check_clock(phy_report_s now);
    if (now != past)
      `uvm_info("reports", $sformatf("%p", now), UVM_HIGH)
    check_config(now);
    check_requests(now);
    check_causes(now);
    check_drain(now);
    check_live_timeout(now);
    check_missed_edges(now);
    check_stall(now);
    check_receiver_drop(now);
    past = now;
  endfunction

  // "pl_clk_req" and its acknowledge precede a transfer on `pl_cfg`, and the
  // sender of the traffic checks only this output
  local function void check_config(phy_report_s now);
    if (now.config_may_pass)
      `AGENT_CHECK_RULE(PhyReportConfigPassesWithClock, now.has_clock,
                  ("expected the clock handshake, actual none"))
    clocks_ready = now.config_waits && now.has_clock ? clocks_ready + 1 : 0;
    if (clocks_ready >= SETTLED_CLOCKS)
      `AGENT_CHECK_RULE(PhyReportConfigGetsClock, now.config_may_pass,
                  ("expected the traffic let through, actual held back"))
    if (past.config_waits && past.config_may_pass && now.config_waits)
      `AGENT_CHECK_RULE(PhyReportConfigKeepsClock, now.config_may_pass,
                  ("expected the clock kept for the packet, actual stopped"))
    if (now.is_awake)
      `AGENT_CHECK_RULE(PhyReportAwakeAdapterHasClock, now.clocks_ungated,
                  ("expected the clocks up after pl_wake_ack, actual gated"))
  endfunction

  local function void check_requests(phy_report_s now);
    if (now.remote_asks_linkerror)
      `AGENT_CHECK_RULE(PhyReportLinkErrorRequestShown, now.linkerror_request_seen,
                  ("expected the remote's LinkError shown, actual nothing"))
    if (now.linkerror_request_seen)
      `AGENT_CHECK_RULE(PhyReportShownLinkErrorWasRequested, now.remote_asks_linkerror,
                  ("expected a LinkError request, actual none"))
  endfunction

  // Without a request of the remote only this die can be the cause. This
  // checker can't determine whether a training with a timeout gives up, nor
  // when exactly the block stops waiting for the Adapter
  local function void check_causes(phy_report_s now);
    bit had_own_cause = has_own_cause;
    bit has_left = past.status == StatusLinkError &&
                   now.status != StatusLinkError;
    if (has_left) begin
      has_own_cause = 0;
      has_remote_asked = 0;
    end
    clocks_unanswered = now.owes_answer ? clocks_unanswered + 1 : 0;

    // Training that reached Active has not failed
    if (has_left || past.status inside {StatusReset, StatusRetrain} &&
                    now.status == StatusActive) has_unsure_cause = 0;
    has_own_cause |= now.failed_itself;
    has_remote_asked |= now.remote_asks_linkerror;
    has_unsure_cause |= now.may_have_failed || phy_control_vif.handshake_timeout != 0 &&
        clocks_unanswered + CROSSING_CLOCKS >= phy_control_vif.handshake_timeout;
    clocks_failed = now.status == StatusLinkError &&
                    has_own_cause == had_own_cause ? clocks_failed + 1 : 0;
    if (clocks_failed <= SETTLED_CLOCKS) return;
    if (has_own_cause || !has_remote_asked)
      `AGENT_CHECK_RULE(PhyReportOwnFailureNamed, !now.only_remote_failed,
                  ("expected a failure of this die, actual the remote's"))
    else if (!has_unsure_cause)
      `AGENT_CHECK_RULE(PhyReportRemoteFailureNamed, now.only_remote_failed,
                  ("expected a failure of the remote alone, actual this die's"))
  endfunction

  // Adapter that is stalled in LinkError still has data to send
  local function void check_drain(phy_report_s now);
    bit is_stalled = now.status == StatusLinkError && now.stall_waits;
    clocks_stalled = is_stalled ? clocks_stalled + 1 : 0;
    if (clocks_stalled > SETTLED_CLOCKS)
      `AGENT_CHECK_RULE(PhyReportStallInLinkErrorDrains, now.drains_adapter,
                  ("expected the Adapter drained, actual not"))
    if (now.drains_adapter)

      // Acknowledge may arrive in the clock in which this starts
      `AGENT_CHECK_RULE(PhyReportDrainHasStall, (now.stall_waits || past.stall_waits) &&
                      StatusLinkError inside {now.status, past.status},
                  ("expected a stall in LinkError, actual %s",
                   status_name(now.status)))
  endfunction

  // LinkError closes the receive path without waiting for the last word, so the
  // edge that captures it may be cut short and the queue behind it may
  // miscount. The queue must be informed before that, and only a new link may
  // use it again. The other exits close the path in order and lose no word
  local function void check_receiver_drop(phy_report_s now);
    bit was_due = linkerror_is_due;
    bit is_up = now.status inside {StatusActive, StatusActivePmnak};

    // On a timeout the PHY closes the mainband before it reports anything else.
    // Without an active link there is no data to lose
    bit fails_now = now.failed_itself || now.remote_asks_linkerror ||
                    now.edge_is_missed || is_up && now.may_have_failed;
    bit was_up = past.status inside {StatusActive, StatusActivePmnak};
    if (now.status == StatusLinkError) begin
      linkerror_is_due = 0;
      linkerror_may_come = 0;
    end else if (past.status == StatusRetrain && is_up)
      linkerror_may_come = 0;

    // Drop follows a cause, together with the hold if the hold has no other
    // reason. In a stall the path may close for a regular exit at the moment of
    // the LinkError cause
    if (was_due || now.status == StatusLinkError ||
        fails_now && now.receiver_holds && !past.receiver_holds && was_up &&
        !past.is_stalled && !now.is_stalled)
      `AGENT_CHECK_RULE(PhyReportDropWithLinkError, now.receiver_drops,
                  ("expected the receive queue dropped in %s, actual kept",
                   status_name(now.status)))
    linkerror_is_due |= fails_now && now.status != StatusLinkError;
    linkerror_may_come |= now.may_have_failed;
    if (is_up && now.may_have_failed) situation_log::note("timeout_in_active");
    if (is_after_reset || past.receiver_drops && !was_up)
      `AGENT_CHECK_RULE(PhyReportDropUntilActive, now.receiver_drops,
                  ("expected the receive queue dropped until Active, actual %s",
                   {"kept in ", status_name(now.status)}))
    else if (was_up && is_up && !was_due && !fails_now)
      `AGENT_CHECK_RULE(PhyReportDropUntilActive, !now.receiver_drops,
                  ("expected the receive queue in use, actual dropped"))
    if (!is_after_reset && !past.receiver_drops && !is_up && !was_due &&
        !fails_now && !linkerror_may_come && now.status != StatusLinkError)
      `AGENT_CHECK_RULE(PhyReportNoDropAtExit, !now.receiver_drops,
                  ("expected the receive queue kept in %s, actual dropped",
                   status_name(now.status)))
    is_after_reset = 0;
  endfunction

  virtual function void write_message(sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    if (packet.is_stall() || packet.has_undefined_info()) return;
    if (packet.direction == SidebandDirectionToRemote) begin
      if (!messages.is_link_management_request(packet.message)) return;
      is_open[packet.message] = 1;
      is_surely_open[packet.message] = 1;
      return;
    end
    foreach (is_open[request])
      if (messages.answers(packet.message, request)) begin
        is_open.delete(request);
        is_surely_open.delete(request);
        return;
      end
  endfunction

  // "The timeout counters must be reset if a sideband message with "Stall"
  // encoding is received", and this output is the training's only indication of
  // one
  local function void check_stall(phy_report_s now);
    bit may_be_ours, is_ours;
    if (now.status != past.status || now.failed_itself ||
        now.remote_asks_linkerror || now.edge_is_missed)
      is_surely_open.delete();
    if (now.stall_comes) begin
      foreach (is_open[request])
        may_be_ours |= is_answered_by(request, arriving.message);
      foreach (is_surely_open[request])
        is_ours |= is_answered_by(request, arriving.message);
    end
    if (is_ours)
      `AGENT_CHECK_RULE(PhyReportStallTold, now.stall_told,
                  ("expected the Stall of %s reported, actual nothing",
                   arriving.message.name()))
    if (now.stall_told)
      `AGENT_CHECK_RULE(PhyReportToldStallWasOne, may_be_ours,
                  ("expected a Stall for a request of this die, actual %s",
                   now.message_comes ? arriving.message.name() : "no message"))
  endfunction

  local function bit is_answered_by(sideband_msg_e request,
                                    sideband_msg_e answer);
    return sideband_message_table::get().answers(answer, request);
  endfunction

  // "The Adapter must respond", and a software register sets how long the PHY
  // waits. The error log needs one report for each edge. The timer of the block
  // may be a few clocks ahead of the pins
  local function void check_missed_edges(phy_report_s now);
    foreach (clocks_owed[i]) follow_owed_edge(i, now.owed_edges[i]);
    if (now.edge_is_missed) begin
      bit has_missed_one = may_be_missed(0) || may_be_missed(1);
      `AGENT_CHECK_RULE(PhyReportToldEdgeWasMissed, has_missed_one,
                  ("expected an edge open for %0d clocks, actual %0d and %0d",
                   phy_control_vif.handshake_timeout, clocks_owed[0], clocks_owed[1]))
      foreach (was_told[i])
        if (may_be_missed(i)) begin
          was_told[i] = 1;
          `AGENT_CHECK_RULE(PhyReportMissedEdgeTold, 1, ("never reported"))
        end
      miss_is_open = 1;
      clocks_after_miss = 0;
    end
    foreach (was_told[i])
      if (phy_control_vif.handshake_timeout != 0 && !was_told[i] &&
          clocks_owed[i] > phy_control_vif.handshake_timeout + CROSSING_CLOCKS) begin
        was_told[i] = 1;
        `AGENT_CHECK_RULE(PhyReportMissedEdgeTold, 0,
                    ("expected %s reported after %0d clocks, actual nothing",
                     i == 0 ? "lp_clk_ack" : "lp_stallack",
                     phy_control_vif.handshake_timeout))
      end
    check_end_after_miss(now);
  endfunction

  // Response may arrive exactly at the time limit
  local function void follow_owed_edge(int unsigned i, bit is_owed);
    if (is_owed) begin
      if (clocks_since[i] != 0) begin
        clocks_owed[i] = 0;
        was_told[i] = 0;
      end
      clocks_since[i] = 0;
      clocks_owed[i]++;
    end else if (clocks_since[i] < SETTLED_CLOCKS) clocks_since[i]++;
    else begin
      clocks_owed[i] = 0;
      was_told[i] = 0;
    end
  endfunction

  local function bit may_be_missed(int unsigned i);
    return phy_control_vif.handshake_timeout != 0 && !was_told[i] &&
           clocks_owed[i] + CROSSING_CLOCKS >= phy_control_vif.handshake_timeout;
  endfunction

  local function void check_end_after_miss(phy_report_s now);
    if (!miss_is_open) return;
    clocks_after_miss++;
    if (now.status != StatusLinkError &&
        clocks_after_miss <= LINKERROR_CLOCKS) return;
    `AGENT_CHECK_RULE(PhyReportMissedEdgeEndsLink, now.status == StatusLinkError,
                ("expected LinkError, actual %s", status_name(now.status)))
    miss_is_open = 0;
  endfunction

  local function void check_live_timeout(phy_report_s now);
    if (timeout_is_open) clocks_after_timeout++;
    if (now.live_timeout && !timeout_is_open) begin
      timeout_is_open = 1;
      clocks_after_timeout = 0;
    end
    if (!timeout_is_open) return;
    if (now.status == StatusLinkError ||
        clocks_after_timeout > LINKERROR_CLOCKS) begin
      `AGENT_CHECK_RULE(PhyReportLiveTimeoutEndsLink, now.status == StatusLinkError,
                  ("expected LinkError, actual %s", status_name(now.status)))
      timeout_is_open = 0;
    end
  endfunction
endclass
