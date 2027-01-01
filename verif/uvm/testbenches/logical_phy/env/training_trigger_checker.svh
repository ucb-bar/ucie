// Design leaves RESET only for a trigger. "The Physical Layer must not
// begin training unless" it observes a trigger, after RDI returned to Reset
// from LinkError, LinkReset or Disabled. Events while RDI was down belong to
// the old link and aren't triggers. After a failed training the design has to
// "wait for a subsequent Link Training trigger", so an earlier one isn't valid
// either. The triggers are software's Start, the transition of the local
// Adapter's request from NOP to Active with RDI in Reset, and two consecutive
// patterns of the remote. A retry that software allows needs no trigger.
//
// With a trigger the design has to start as soon as RESET may end. A training
// that runs when RDI goes down belongs to the old link, so it has to enter
// TRAINERROR without any further progress. SBINIT is the exception. Once its
// handshake has completed "the UCIe Module must exit to MBINIT", so it
// completes first, and the handshake into TRAINERROR follows immediately. Only
// LinkError ends SBINIT directly, because the Physical Layer has to be in
// TRAINERROR while LinkError lasts. RDI may leave LinkReset and Disabled only
// with "all necessary actions" done, which are the end of that training and
// RESET
class training_trigger_checker extends uvm_subscriber #(sideband_packet);
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] MBINIT_CODE = 2;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // Two patterns count if no packet and no partial word arrived between them,
  // and if both started in RESET after RDI returned. The spec doesn't limit the
  // low time between the two, and a Receiver on the forwarded clock can't
  // detect a longer one, so the design may accept them with any gap. The design
  // has to accept patterns that are consecutive at the remote.
  // start_pattern_checker states the design's requirement for the second one.
  //
  // Design discards a truncated word in RESET without a report, so it also
  // starts on two whole patterns with only partial words between them, of a
  // pattern or of a packet. Both cases are a known deviation and are counted
  // separately
  localparam int unsigned PATTERNS_IN_A_ROW = 2;
  localparam realtime LONGEST_GAP = start_pattern_checker::ROUND_TIME +
                                    start_pattern_checker::PATTERN_TIME;
  localparam realtime FINDING_TIME =
      (start_pattern_checker::LOW_UI + start_pattern_checker::RECEIVE_CLOCKS) *
      start_pattern_checker::SIDEBAND_UI;

  // Starts at the end of the minimum time in RESET, as for the retries
  localparam realtime LONGEST_START = training_retry_checker::LONGEST_START;

  // Chosen for this testbench, because the spec has no value. Time to
  // TRAINERROR for LinkError in SBINIT, and to the first bit of the handshake
  // after a completed SBINIT
  localparam realtime LONGEST_END = 1us;

  // State pin changes one or two clocks after the state, and a trigger this
  // close to a limit may count or not
  localparam realtime SLACK = 5ns;

  localparam realtime LOOKS_EVERY = 50ns;

  // The monitor reports a message at its last bit
  localparam realtime REQUEST_TIME = 80ns + SLACK;

  typedef enum int {StaleTriggerStartWithdrawn, StaleTriggerRemotePattern} stale_trigger_e;

  realtime residency_minimum;
  int unsigned starts_judged;
  int unsigned retries;
  int unsigned ended_with_rdi;
  int unsigned finished_sbinit;

  // Stale triggers that correctly started no training
  int unsigned stale_messages_remaining;

  broken_message_checker corrupted_messages;
  local virtual control_if control_vif;
  local virtual rdi_if rdi_vif;

  // Latest time at which each trigger was visible. Start is a level, so a bit
  // that is still set counts
  local realtime start_seen = -1;
  local realtime request_seen = -1;
  local realtime pattern_seen = -1;
  local int unsigned in_a_row;
  local int unsigned in_close_row;
  local realtime last_pattern;
  local realtime row_start;

  // Start times of the last two consecutive patterns
  local realtime pattern_start;
  local realtime pair_start = -1;

  // The same with partial words allowed in between
  local int unsigned pieced_in_a_row;
  local realtime pieced_pair_start = -1;
  local bit has_packet_piece;
  local bit is_packet_in_pair;
  int unsigned known_on_cut_pattern;
  int unsigned known_on_cut_packet;
  local realtime reset_since;

  // Request for LinkReset or Disabled that RDI hasn't followed yet. The
  // request belongs to the old link, so RDI has to complete that transition
  // before a training may start, and the transition waits for the clock
  // handshake of the local Adapter. The spec doesn't limit this time
  local bit is_move_pending;
  realtime clock_waited;

  // Only triggers after this time count
  local realtime waits_since;
  local realtime down_since;
  local realtime trained_since;
  local bit has_to_end;

  // Training that ran when RDI went down hasn't reached RESET yet
  local bit reset_pending;
  local realtime end_request_seen = -1;
  local realtime longest_request;
  local realtime longest_wait;
  local bit is_down;
  local logic [3:0] down_state;
  local logic [3:0] last_request;
  local logic [3:0] last_link_state;

  `uvm_component_utils(training_trigger_checker)

  covergroup old_triggers with function sample(stale_trigger_e trigger,
                                               logic [3:0] state);
    option.per_instance = 1;
    option.comment = "seen while RDI was down, and none in Reset after it";
    kind: coverpoint trigger;
    was_in: coverpoint state {
      bins linkreset = {StatusLinkReset};
      bins disabled = {StatusDisabled};
      bins linkerror = {StatusLinkError};
    }
    both: cross kind, was_in;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    old_triggers = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(
            this, "", "control", control_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "an interface of the testbench is missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(negedge control_vif.has_new_start);
        if (control_vif.starts_training === 1) continue;
        start_seen = $realtime;
      end
      forever begin
        @(rdi_vif.lp_state_req);
        if (last_request === RequestNop && rdi_vif.lp_state_req === RequestActive)
          request_seen = $realtime;
        last_request = rdi_vif.lp_state_req;
        if (rdi_vif.lp_state_req inside {RequestLinkReset, RequestDisabled} &&
            rdi_vif.lp_state_req !== rdi_vif.pl_state_sts) is_move_pending = 1;
      end
      forever begin
        @(rdi_vif.pl_state_sts);
        if (control_vif.reset === 0) follow_rdi();
      end
      forever begin
        @(control_vif.link_state);
        if (control_vif.reset === 0) follow_state();
        last_link_state = control_vif.link_state;
      end
      judge_waits();

      // Monitor doesn't report a partial word as a packet
      forever begin
        @(corrupted_messages.has_piece);
        in_a_row = 0;
        has_packet_piece |= !corrupted_messages.is_piece_of_pattern;
      end
      forever begin
        @(negedge control_vif.reset);
        is_down = 0;
        has_to_end = 0;
        reset_pending = 0;
        is_move_pending = 0;
        trained_since = 0;
        waits_since = $realtime;
        reset_since = $realtime;
      end
    join
  endtask

  // After a training the next one requires a new trigger. If RDI went down
  // during the training and returned to Reset, the local Adapter may already
  // have requested the next one
  local function void follow_state();
    if (control_vif.link_state === SBINIT_CODE) trained_since = $realtime;
    if (control_vif.link_state === SBINIT_CODE) is_move_pending = 0;
    if (control_vif.link_state === RESET_CODE) begin
      reset_pending = 0;
      reset_since = $realtime;
    end
    if (control_vif.link_state inside {TRAINERROR_CODE, RESET_CODE}) begin
      if (!(last_link_state inside {TRAINERROR_CODE, RESET_CODE}) &&
          waits_since <= trained_since) waits_since = $realtime;
      ended_with_rdi += has_to_end;
      if (has_to_end && last_link_state === SBINIT_CODE) judge_early_end();
      has_to_end = 0;
    end else if (has_to_end && last_link_state === SBINIT_CODE &&
                 control_vif.link_state === MBINIT_CODE &&
                 down_state !== StatusLinkError) begin
      finished_sbinit++;
      fork
        judge_end_request();
      join_none
    end else if (has_to_end && $realtime - down_since > SLACK) begin
      has_to_end = 0;
      `uvm_error("training_ends_with_rdi_link_error", $sformatf(
          {"expected TRAINERROR next, as RDI went to %s at %0t in state %0d, ",
           "actual state %0d"}, status_name(down_state), down_since,
          last_link_state, control_vif.link_state))
    end
  endfunction

  local function void expect_end();
    has_to_end = 1;
    reset_pending = 1;
    if (control_vif.link_state === SBINIT_CODE && down_state === StatusLinkError)
      fork
        judge_sbinit_end();
      join_none
  endfunction

  local task judge_sbinit_end();
    realtime since = $realtime;
    #(LONGEST_END);
    if (has_to_end && down_state === StatusLinkError &&
        trained_since <= since && control_vif.reset === 0 &&
        control_vif.link_state === SBINIT_CODE)
      `uvm_error("training_ends_with_rdi_link_error", $sformatf(
          "expected the end of SBINIT within %0t of LinkError, actual none",
          LONGEST_END))
  endtask

  // Only a timeout, LinkError or software's Start ends SBINIT early
  local function void judge_early_end();
    realtime ran_for = $realtime - trained_since;
    if (down_state === StatusLinkError || control_vif.has_new_start === 1 ||
        start_seen > trained_since ||
        ran_for + SLACK > control_vif.state_timeout *
                          logical_phy_config::CLOCK_PERIOD) return;
    `uvm_error("training_ends_with_rdi_link_error", $sformatf(
        {"expected MBINIT after SBINIT, as RDI only went to %s at %0t, ",
         "actual state %0d after %0t"}, status_name(down_state), down_since,
        control_vif.link_state, ran_for))
  endfunction

  // Either side may start it, because the remote's Adapter is also informed of
  // the end
  local task judge_end_request();
    realtime since = $realtime - SLACK;
    fork
      begin
        fork
          wait (end_request_seen >= since || control_vif.reset !== 0);
          #(LONGEST_END + REQUEST_TIME);
        join_any
        disable fork;
      end
    join
    if (control_vif.reset !== 0) return;
    if (end_request_seen < since)
      `uvm_error("training_ends_with_rdi_link_error", $sformatf(
          {"expected a handshake into TRAINERROR within %0t of MBINIT at %0t, ",
           "as RDI went to %s at %0t, actual none"}, LONGEST_END, since,
          status_name(down_state), down_since))
    else if (end_request_seen - since > longest_request)
      longest_request = end_request_seen - since;
  endtask

  // Shortest delay from a trigger to a training
  local task judge_waits();
    realtime since = -1;
    forever begin
      #(LOOKS_EVERY);
      if (control_vif.reset !== 0 || is_down ||
          control_vif.link_state !== RESET_CODE || !has_to_start()) begin
        since = -1;
        continue;
      end
      if (since < 0) since = $realtime;
      if (is_move_pending && rdi_vif.pl_clk_req !== rdi_vif.lp_clk_ack) begin
        since += LOOKS_EVERY;
        clock_waited += LOOKS_EVERY;
      end
      if ($realtime - since > longest_wait) longest_wait = $realtime - since;
      if ($realtime - since > residency_minimum + LONGEST_START) begin
        `uvm_error("trigger_starts_training", $sformatf(
            {"expected a training, actual RESET since %0t with Start at %0t, ",
             "the request at %0t and the pattern at %0t"},
            waits_since, start_seen, request_seen, pattern_seen))
        since = -1;
        waits_since = $realtime;
      end
    end
  endtask

  local function bit has_to_start();
    return control_vif.has_new_start === 1 ||
           start_seen > waits_since || request_seen > waits_since ||
           row_start > waits_since && row_start > reset_since &&
           in_close_row >= PATTERNS_IN_A_ROW && $realtime > pattern_seen;
  endfunction

  local function void follow_rdi();
    if (is_link_down(rdi_vif.pl_state_sts) &&
        rdi_vif.pl_state_sts !== StatusReset) begin
      if (!is_down) down_since = $realtime;
      is_down = 1;
      down_state = rdi_vif.pl_state_sts;
      is_move_pending = 0;
      if (!(control_vif.link_state inside {TRAINERROR_CODE, RESET_CODE}))
        expect_end();
    end else if (is_down) begin
      if (rdi_vif.pl_state_sts === StatusReset && reset_pending &&
          down_state !== StatusLinkError)
        `uvm_error("rdi_waits_for_reset", $sformatf(
            {"expected %s until the training from %0t is in RESET, actual ",
             "Reset with the LTSM in %0d"}, status_name(down_state),
            trained_since, control_vif.link_state))
      reset_pending = 0;
      is_down = 0;
      waits_since = $realtime;
      fork
        find_stale_messages(down_since, down_state);
      join_none
    end
  endfunction

  virtual function void write(sideband_packet t);
    if (!t.is_clock_pattern && t.message == SidebandMsgTrainErrorEntryReq)
      end_request_seen = t.start_time;
    if (t.direction != SidebandDirectionFromRemote) return;
    if (!t.is_clock_pattern) begin
      in_a_row = 0;
      pieced_in_a_row = 0;
      if (t.message inside {SidebandMsgLinkMgmtRdiReqLinkReset,
                            SidebandMsgLinkMgmtRdiReqDisable}) is_move_pending = 1;
      return;
    end
    in_a_row++;
    pieced_in_a_row++;
    if (in_a_row > 1) pair_start = pattern_start;
    if (pieced_in_a_row > 1) begin
      pieced_pair_start = pattern_start;
      is_packet_in_pair = has_packet_piece;
    end
    has_packet_piece = 0;
    pattern_start = t.start_time;
    if (in_a_row == 1 || $realtime - last_pattern > LONGEST_GAP) begin
      row_start = t.start_time;
      in_close_row = 0;
    end
    in_close_row++;
    last_pattern = $realtime;
    if (in_a_row >= PATTERNS_IN_A_ROW) pattern_seen = $realtime + FINDING_TIME;
  endfunction

  // Trigger in the same cycle as RDI's change still counts
  local function bit has_trigger();
    return control_vif.has_new_start === 1 || start_seen > waits_since ||
           request_seen >= waits_since || is_new(pair_start);
  endfunction

  local function bit is_new(realtime pair);
    return pair >= waits_since && pair >= reset_since;
  endfunction

  // Checker of the retries determines whether this start is a retry
  function void judge_start(bit is_retry);
    judging_log::note(get_name());
    starts_judged++;
    trained_since = $realtime;
    if (is_retry) begin
      retries++;
      return;
    end

    // Both may change simultaneously, and the new training then ends
    // immediately
    if (is_down && $realtime - down_since <= SLACK) expect_end();
    else if (is_down)
      `uvm_error("trains_in_reset", $sformatf(
          "expected no training with RDI in %s since %0t",
          status_name(down_state), down_since))
    else if (!has_trigger() && is_new(pieced_pair_start)) begin
      string piece = is_packet_in_pair ? "packet" : "pattern";
      if (is_packet_in_pair) known_on_cut_packet++;
      else known_on_cut_pattern++;
      `uvm_info("known_deviation", $sformatf(
          "start on a cut pair, cut %s between the two patterns from %0t on",
          piece, pieced_pair_start), UVM_LOW)
    end else if (!has_trigger())
      `uvm_error("trains_on_trigger", $sformatf(
          {"expected a trigger after %0t with RESET since %0t, actual last ",
           "seen: Start %0t, request %0t, two patterns from %0t on"},
          waits_since, reset_since, start_seen, request_seen, pair_start))
  endfunction

  // Each start checks whether the design had to stay in RESET. This function
  // reports a valid trigger to leave it
  local task find_stale_messages(realtime from, logic [3:0] state);
    realtime until_then = $realtime;
    bit has_start = start_seen > from && control_vif.has_new_start !== 1;
    bit has_pattern = pattern_seen > from && pattern_seen <= until_then;
    if (!has_start && !has_pattern) return;
    #(residency_minimum + LONGEST_START);
    if (waits_since != until_then || is_down || has_trigger() ||
        control_vif.reset !== 0 || control_vif.link_state !== RESET_CODE) return;
    stale_messages_remaining++;
    if (has_start) old_triggers.sample(StaleTriggerStartWithdrawn, state);
    if (has_pattern) old_triggers.sample(StaleTriggerRemotePattern, state);
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("training_triggers_summary", $sformatf(
        {"%0d trainings checked, %0d of them retries, %0t waited for the clock ",
         "of the local Adapter with an old request open, %0d old triggers left ",
         "alone, a trigger waited %0t at most, %0d ended as RDI went down, ",
         "%0d of them after SBINIT with a handshake after %0t at most"},
        starts_judged, retries, clock_waited, stale_messages_remaining, longest_wait,
        ended_with_rdi, finished_sbinit, longest_request), UVM_LOW)
    `uvm_info("defined_start_reqs", $sformatf(
        "starts on a cut pair, cut pattern %0d, cut packet %0d",
        known_on_cut_pattern, known_on_cut_packet), UVM_LOW)
  endfunction
endclass
