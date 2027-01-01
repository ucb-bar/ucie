// Checks the design's Track Lane while the link is up. Track carries the
// pattern that the remote requests, in the phase of TCKP. At any other time
// Track is static, or released where the remote's Receivers are terminated
class track_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_packet #(sideband_packet, track_checker) packet_imp;
  uvm_analysis_imp_event #(layer_event, track_checker) event_imp;

  remote_link_status status;

  localparam logic [3:0] LINKINIT_CODE = 4;
  localparam logic [3:0] ACTIVE_CODE = 5;
  virtual control_if control_vif;

  int unsigned patterns_checked;
  int unsigned patterns_started;
  local realtime longest_start;

  // Spec defines no time for the start of the pattern. A remote that
  // samples for this long has to receive part of it
  localparam realtime LATEST_START = 1us;

  // Training holds Track low, and in ACTIVE Track takes its park level. This is
  // the time from the report on RDI until that level is on the wire
  localparam realtime ENTRY_TIME = 100ns;

  // After the end of a pattern the design needs a few cycles to release Track
  localparam realtime LETTING_GO = 100ns;
  local realtime exceeded_since;
  int unsigned idles_released;

  local bit is_wanted;
  local realtime wanted_since;
  local bit has_started;
  local int unsigned still;

  // Design has reported the end of the pattern
  local bit is_over = 1;

  // Track had an edge without a clock edge, on its transition to the park level
  local bit has_left_clock;

  // The remote requests a pattern, and the response isn't sent yet
  local bit is_requested_now;

  local bit is_local_side_up;
  local realtime local_side_up_since;
  local bit has_last;
  local bit last_track;

  // Park level after the last pattern. A Retrain in between doesn't change
  // the alternation
  local bit had_pattern;

  // Design responded, and no edge has occurred yet. If a Retrain interrupts
  // the pattern at that point, it is unknown whether the pattern counts for the
  // alternation, so the next level is only recorded
  local bit is_unseen;
  local bit is_turn_unknown;
  int unsigned turns_judged;
  int unsigned turns_unknown;
  local bit has_held_level;
  local bit held_level;

  // Remote's recalibration on the wire, from its request to the design's
  // response to its end. A recalibration that a Retrain interrupts stays open
  // until the next LINKINIT
  local bit is_flow_open;

  // From RDI's transition out of Active until Track is low for the training.
  // `exit_level` is the last driven level, at any time
  local bit is_leaving;
  local bit has_shown_active;
  local bit exit_level;
  localparam realtime TIME_TO_LOW = 100ns;
  int unsigned exits_judged;
  int unsigned exits_in_flow;

  // Each rule is reported at most once per pattern
  local bit is_reported[string];

  `uvm_component_utils(track_checker)

  covergroup track_patterns with function sample(bit has_quarter_clock,
                                                 data_rate_e at_rate);
    option.per_instance = 1;
    option.comment = "RECAL-04, the design's Track pattern";
    quarter_clock: coverpoint has_quarter_clock;
    speed: coverpoint at_rate;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
    track_patterns = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "software's pins are missing")
  endfunction

  // After this time `transmit_lane_checker` checks Track
  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        wait (is_leaving && control_vif.link_state !== ACTIVE_CODE);
        #(TIME_TO_LOW);
        is_leaving = 0;
      end
    join_none
    forever begin
      @(control_vif.link_state);
      if (control_vif.link_state === LINKINIT_CODE) is_flow_open = 0;
    end
  endtask

  // TRAINERROR releases the Lanes a few cycles before RDI can show the state
  virtual function void write_packet(sideband_packet t);
    if (!t.is_clock_pattern && t.message == SidebandMsgTrainErrorEntryReq)
      is_local_side_up = 0;
    if (is_exit(t.message)) end_pattern();
    else if (t.direction == SidebandDirectionToRemote)
      case (t.message)
        SidebandMsgRecalTrackPatternInitResp: start_pattern();
        SidebandMsgRecalTrackPatternDoneResp: begin
          is_flow_open = 0;
          is_over = 1;
          exceeded_since = $realtime;
        end
        default: ;
      endcase
    else if (t.message == SidebandMsgRecalTrackPatternInitReq) begin
      is_requested_now = 1;
      is_flow_open = 1;
    end
    else if (t.message == SidebandMsgRecalTrackPatternDoneReq) end_pattern();
  endfunction

  // Design is leaving ACTIVE, which also ends the pattern
  local function bit is_exit(sideband_msg_e message);
    return message inside {
        SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiRspRetrain,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiRspLinkReset,
        SidebandMsgLinkMgmtRdiReqDisable, SidebandMsgLinkMgmtRdiRspDisable,
        SidebandMsgLinkMgmtRdiReqLinkError, SidebandMsgLinkMgmtRdiRspLinkError,
        SidebandMsgTrainErrorEntryReq};
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) begin
      forget();
      is_leaving = 0;
      has_shown_active = 0;
    end
    if (t.kind != LayerEventStatusChanged) return;
    if (is_active(t.now.pl_state_sts)) begin
      is_leaving = 0;
      local_side_up_since = $realtime;
    end else if (has_shown_active) begin
      is_leaving = 1;
      exits_judged += !is_flow_open;
      exits_in_flow += is_flow_open;
    end
    if (is_link_down(t.now.pl_state_sts)) forget();
    is_local_side_up = is_active(t.now.pl_state_sts);
    has_shown_active = is_local_side_up;
  endfunction

  local function void forget();
    leave_active();
    had_pattern = 0;
    has_held_level = 0;
    is_unseen = 0;
    is_turn_unknown = 0;
    is_local_side_up = 0;
  endfunction

  local function void start_pattern();
    is_requested_now = 0;

    // Level after the last pattern hasn't been checked
    is_turn_unknown |= is_unseen || had_pattern;
    is_unseen = 1;

    // Remote has left, so it no longer needs a pattern. The design may
    // still send one until it leaves as well
    if (status.state == StatePhyRetrain && may_use_track()) begin
      is_over = 0;
      has_left_clock = 0;
    end
    if (status.state != StateActive) return;
    is_reported.delete();
    is_wanted = 1;
    wanted_since = $realtime;
    has_started = 0;
    is_over = 0;
    has_left_clock = 0;
    still = 0;
  endfunction

  local function void end_pattern();
    if (!is_wanted) return;
    is_wanted = 0;
    judging_log::note(get_name());
    patterns_checked++;
    track_patterns.sample(status.receives_quarter_rate(), status.rate);
    if (!has_started && $realtime > wanted_since + LATEST_START)
      complain("track_sent", "a pattern on Track, actual none");
  endfunction

  virtual function void write(mainband_slice t);
    if (t.drives.track) foreach (t.levels[ui]) judge_exit(t.levels[ui].track);
    if (!may_use_track()) begin
      leave_active();
      return;
    end
    foreach (t.levels[ui]) take(t.levels[ui], t.drives.track);
  endfunction

  // Track rises only for a recalibration and for the transition to the park
  // level when the link comes up
  local function void judge_exit(bit level);
    if (is_leaving && level && !exit_level && !is_flow_open &&
        !is_entering()) begin
      // One report per exit is sufficient
      is_leaving = 0;
      `uvm_error("track_rises_at_exit", $sformatf(
          "at %s expected no rise of Track without a recalibration, actual one",
          status.rate.name()))
    end
    exit_level = level;
  endfunction

  // Calibration is defined for "while in ACTIVE", which refers to the design's
  // own state. The design may enter ACTIVE before the remote does and leave
  // after it
  local function bit may_use_track();
    return status.state == StateActive ||
           status.state == StateLinkInit && is_local_side_up ||
           status.state == StatePhyRetrain && control_vif.link_state === ACTIVE_CODE;
  endfunction

  local function void leave_active();
    is_wanted = 0;
    is_over = 1;
    is_requested_now = 0;
    has_last = 0;
    is_reported.delete();
  endfunction

  local function void take(lane_levels_s now, bit is_driven);
    bit moves = has_last && now.track != last_track;

    // Domain Reset releases Track before RDI shows the reset
    if (control_vif.is_remote_terminated) judge_drive(is_driven);
    else if (!is_driven && is_local_side_up && control_vif.reset === 0)
      complain("track_driven", "Track driven, actual released");
    if (is_wanted) judge_pattern(now, moves);
    else if (is_over) judge_rest(now, moves);
    else judge_end(now, moves);
    last_track = now.track;
    has_last = 1;
  endfunction

  // Termination pulls an idle Lane low, so holding it high costs power
  local function void judge_drive(bit is_driven);
    if (is_wanted) begin
      if (has_started && !is_driven)
        complain("track_driven", "Track driven in the pattern, actual released");
      return;
    end
    if (!is_local_side_up || is_entering() || is_requested_now || !is_over ||
        $realtime < exceeded_since + LETTING_GO) return;
    idles_released++;
    if (is_driven)
      complain("track_released", "Track released after a pattern, actual driven");
  endfunction

  local function void judge_pattern(lane_levels_s now, bit moves);
    if (moves && !has_started) note_start();
    if (!has_started) return;
    note_pattern();
    still = moves ? 0 : still + 1;
    if (now.track != now.clock_p)
      complain("track_in_phase", $sformatf("Track at the level of TCKP, %0d",
                                           now.clock_p));
    if (still >= (status.receives_quarter_rate() ? QUARTER_RATE_CYCLE_UI / 2
                                                 : 1))
      complain("track_runs", "an edge for each edge of TCKP, actual none");
  endfunction

  local function void note_start();
    realtime waited = $realtime - wanted_since;
    has_started = 1;
    patterns_started++;
    if (waited > longest_start) longest_start = waited;
    if (waited > LATEST_START)
      complain("track_sent", $sformatf("a pattern within %0t, actual %0t",
                                       LATEST_START, waited));
  endfunction

  // After a request to stop, the pattern may continue for some time. Track
  // still follows the clock, except for the one transition to its park level
  local function void judge_end(lane_levels_s now, bit moves);
    if (!moves) return;
    if (has_left_clock)
      complain("track_in_phase",
               "one step to the resting level at most, actual another edge");
    has_left_clock = now.track != now.clock_p;

    // Pattern that is no longer awaited still counts for the alternation of
    // the level
    if (!has_left_clock) note_pattern();
  endfunction

  local function void note_pattern();
    had_pattern = 1;
    is_unseen = 0;
  endfunction

  local function void judge_rest(lane_levels_s now, bit moves);
    if (control_vif.is_remote_terminated) return;
    if (!is_local_side_up || is_entering() && !(moves && last_track)) return;
    if (moves && is_requested_now)
      complain("track_after_resp",
               "the pattern after the response, actual before that");
    else if (moves)
      complain("track_is_static", "a still Track, actual an edge");
    if (!had_pattern && !is_unseen || is_requested_now) return;
    is_turn_unknown |= is_unseen;
    had_pattern = 0;
    is_unseen = 0;
    turns_unknown += has_held_level && is_turn_unknown;
    turns_judged += has_held_level && !is_turn_unknown;
    if (has_held_level && !is_turn_unknown && held_level == now.track)
      complain("track_idle_level_alternates", $sformatf(
          "Track held at %0d after this pattern, actual %0d", !held_level,
          now.track));
    is_turn_unknown = 0;
    has_held_level = 1;
    held_level = now.track;
  endfunction

  local function bit is_entering();
    return $realtime < local_side_up_since + ENTRY_TIME;
  endfunction

  local function void complain(string rule_id, string what);
    if (is_reported.exists(rule_id)) return;
    is_reported[rule_id] = 1;
    `uvm_error(rule_id, $sformatf("at %s expected %s", status.rate.name(),
                                  what))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("track_patterns_summary", $sformatf(
        "%0d patterns checked, begun within %0t, released in %0d UI",
        patterns_checked, longest_start, idles_released), UVM_LOW)
    `uvm_info("track_toggles", $sformatf(
        "%0d park levels checked, %0d after a truncated pattern",
        turns_judged, turns_unknown), UVM_LOW)
    `uvm_info("track_at_exit", $sformatf(
        "%0d exits from Active checked, %0d with a recalibration open",
        exits_judged, exits_in_flow), UVM_LOW)
  endfunction
endclass
