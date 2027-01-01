// Checks the clock that the design forwards. The clock runs with each burst and
// during the postamble after it, parks by the rules, and keeps the phase
// relation
class forwarded_clock_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_packet #(sideband_packet, forwarded_clock_checker)
      packet_imp;
  uvm_analysis_imp_event #(layer_event, forwarded_clock_checker) event_imp;

  local virtual control_if control_vif;
  local bit is_local_side_up;

  remote_link_status status;
  rate_change_watch rate_changes;

  int unsigned bursts_checked;
  int unsigned parks_checked;
  int unsigned changes_checked;

  // Running clock changes in every UI, so a clock without a change for this
  // long is parked
  localparam int unsigned STILL_IN_PARK = 3;
  localparam int unsigned LOW_BEFORE_START_MOST = GROUP_UI;

  local lane_levels_s last;
  local bit has_last;
  local realtime next_start;
  local data_rate_e rate;
  local training_state_e state;

  // Set during a change of the rate, in which the clock may still run initially
  local bit is_in_change;
  local bit has_stopped;
  local int unsigned high_for;
  local int unsigned low_for;

  // Remaining UI for which the clock has to run after the last high Valid
  local int unsigned edges_pending;
  local int unsigned postamble;
  local int unsigned still;
  local bit is_low_before_start;

  // Remote requested clock and Track for its calibration, and the design
  // may need a few cycles to stop them after its last response
  localparam realtime STOP_TIME = 100ns;
  local bit runs_on_request;

  // RXCLKCAL requested the clock, regardless of other requests
  local bit calibrates_clock;
  local realtime may_run_until;

  // Burst pattern that the design was requested to send. An idle time that
  // isn't a whole number of groups leaves no legal park time, so the clock runs
  // until the last burst. That is a documented deviation for a debug setting
  // only
  local pattern_settings pattern;
  local bit is_in_uneven_pattern;
  local int unsigned pattern_ui;
  local int unsigned pattern_frames;
  int unsigned idles_checked;

  // State since the last burst of this visit of ACTIVE
  local bit had_burst;
  local int unsigned ui_since_frame;

  // Collected since the last burst. A Track pattern lets the clock run between
  // two bursts
  local bit park_levels[$];
  local bit has_last_park;
  local bit last_park_level;

  // Each rule is reported at most once per burst
  local bit is_reported[string];

  `uvm_component_utils(forwarded_clock_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) is_local_side_up = 0;
    if (t.kind == LayerEventStatusChanged)
      is_local_side_up = is_active(t.now.pl_state_sts);
  endfunction

  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote) begin
        runs_on_request = 0;
        calibrates_clock = 0;
        pattern = null;
      end
      return;
    end
    note_pattern(t);
    if (t.direction == SidebandDirectionFromRemote) begin
      if (t.message inside {SidebandMsgMbTrainRxClkCalStartReq,
                            SidebandMsgRecalTrackPatternInitReq})
        runs_on_request = 1;
      if (t.message == SidebandMsgMbTrainRxClkCalStartReq) calibrates_clock = 1;
    end else if (t.message inside {SidebandMsgMbTrainRxClkCalDoneResp,
                                   SidebandMsgRecalTrackPatternDoneResp,
                                   SidebandMsgPhyRetrainRetrainStartReq}) begin
      // End of a recalibration that the remote continued into the training
      // doesn't cancel the request of RXCLKCAL
      if (t.message != SidebandMsgRecalTrackPatternDoneResp) calibrates_clock = 0;
      runs_on_request = calibrates_clock;
      may_run_until = $realtime + STOP_TIME;
    end
  endfunction

  // Design sends patterns for its own Transmitter tests and for the
  // remote's Receiver tests
  local function void note_pattern(sideband_packet t);
    bit is_local_test = t.direction == SidebandDirectionToRemote;
    if (t.message inside {SidebandMsgStartTxInitDToCPointTestReq,
                          SidebandMsgStartTxInitDToCEyeSweepReq} && is_local_test ||
        t.message inside {SidebandMsgStartRxInitDToCPointTestReq,
                          SidebandMsgStartRxInitDToCEyeSweepReq} && !is_local_test) begin
      pattern = pattern_settings::from_message(t.message_info, t.data, 0);
      pattern_frames = 0;
    end else if (t.message inside {SidebandMsgEndTxInitDToCPointTestReq,
                               SidebandMsgEndTxInitDToCEyeSweepReq} && is_local_test ||
             t.message inside {SidebandMsgEndRxInitDToCPointTestReq,
                               SidebandMsgEndRxInitDToCEyeSweepReq} && !is_local_test)
      pattern = null;
  endfunction

  local function bit is_uneven();
    return pattern != null && pattern.is_burst_mode &&
           pattern.iterations > 1 && pattern.idle_ui % GROUP_UI != 0;
  endfunction

  // From the first UI of the first burst to the last UI of the last burst
  local function int unsigned pattern_length();
    return 32'(pattern.iterations) *
           (32'(pattern.burst_ui) + 32'(pattern.idle_ui)) -
           32'(pattern.idle_ui);
  endfunction

  // After the last burst the clock stops on the grid of the first burst
  local function int unsigned rest_of_group();
    return is_uneven() ? (GROUP_UI - pattern_length() % GROUP_UI) % GROUP_UI :
                         0;
  endfunction

  local function void follow_pattern(lane_levels_s now, bit moves);
    if (!is_in_uneven_pattern) begin
      if (!is_uneven() || !now.valid || edges_pending > 0) return;
      is_in_uneven_pattern = 1;
      pattern_ui = 0;
    end else if (has_last && !moves)
      complain("clock_runs_in_partial_idle",
               "a clock that runs up to the last burst, actual none");
    pattern_ui++;
    if (pattern == null || pattern_ui >= pattern_length())
      is_in_uneven_pattern = 0;
  endfunction

  // Without a clock during an idle time, a Receiver can't determine its length
  local function void judge_idle();
    int unsigned apart = ui_since_frame + 1;
    int unsigned wanted;
    if (pattern == null || !pattern.is_burst_mode) return;
    if (pattern_frames > 0) begin
      wanted = GROUP_UI;
      if (pattern_frames % (32'(pattern.burst_ui) / GROUP_UI) == 0) begin
        wanted += 32'(pattern.idle_ui);
        judging_log::note(get_name());
        idles_checked++;
      end
      if (apart != wanted)
        complain("idle_count", $sformatf("frames %0d UI apart, actual %0d",
                                         wanted, apart));
    end
    pattern_frames++;
    if (pattern_frames == 32'(pattern.iterations) * 32'(pattern.burst_ui) /
                          GROUP_UI) pattern_frames = 0;
  endfunction

  // 1 if the remote requested a free-running clock in its parameters or for a
  // recalibration
  function bit may_run_free();
    return status.local_parameters.requests_running_clock || runs_on_request ||
           $realtime < may_run_until;
  endfunction

  // Before RXCLKCAL the clock also stops for a remote that requested a
  // free-running clock
  local function bit has_to_stop();
    return !runs_on_request && $realtime >= may_run_until &&
           (!status.local_parameters.requests_running_clock ||
            state inside {[StateMbInitRepairVal:StateMbTrainDataVref]});
  endfunction

  // In the test of the clock Lanes each clock Lane is tested separately
  virtual function void write(mainband_slice t);
    if (!t.drives.clock || !(status.state inside {[StateMbInitRepairVal:StateActive],
                                                  StatePhyRetrain})) begin
      forget();
      return;
    end
    if (t.rate != rate || t.start > next_start + t.unit_interval()) forget();
    if (status.state != state) enter_state();
    rate = t.rate;
    next_start = t.end_time();
    if (rate_changes.is_changing != is_in_change) begin
      if (is_in_change) judge_change();
      forget();
      start_change(rate_changes.is_changing);
    end
    foreach (t.levels[ui])
      if (is_in_change) take_in_change(t.levels[ui]);
      else take(t.levels[ui]);
  endfunction

  local function void start_change(bit is_changing);
    is_in_change = is_changing;
    has_stopped = 0;
    high_for = 0;
    low_for = 0;
    is_reported.delete();
  endfunction

  // Phase 1 is low in the park state of both clock modes. The design may drive
  // phase 2 to the park level of the new rate while the pins still run at the
  // old rate, so both levels are correct there
  local function void take_in_change(lane_levels_s now);
    high_for = now.clock_p ? high_for + 1 : 0;
    low_for = now.clock_p ? 0 : low_for + 1;
    if (high_for >= STILL_IN_PARK)
      complain("clock_low_in_rate_change", "TCKP low, actual a high park");
    if (has_stopped && now.clock_p)
      complain("clock_low_in_rate_change", "TCKP low, actual a rise");
    if (low_for >= STILL_IN_PARK) has_stopped = 1;
  endfunction

  local function void judge_change();
    judging_log::note(get_name());
    changes_checked++;
    if (!has_stopped)
      complain("clock_low_in_rate_change",
               "a clock that stops, actual one that runs on");
  endfunction

  local function void forget();
    has_last = 0;
    edges_pending = 0;
    is_in_uneven_pattern = 0;
    pattern_frames = 0;
    still = 0;
    is_low_before_start = 0;
    enter_state();
  endfunction

  local function void enter_state();
    state = status.state;
    had_burst = 0;
    park_levels.delete();
    has_last_park = 0;
  endfunction

  local function bit is_quarter_rate();
    return status.local_parameters.requests_quarter_rate &&
           may_run_quarter_rate(rate);
  endfunction

  // Spec defines one length for each state. The register
  // remote_rx_postamble_words is documented to lengthen it, but only in the
  // states below. The design may enter ACTIVE one message before the remote,
  // which is visible on RDI
  function int unsigned postamble_ui();
    int unsigned least = postamble_groups(is_quarter_rate()) * GROUP_UI;
    int unsigned wanted = 32'(control_vif.postamble_words) * WORD_UI;
    if (!(state inside {[StateMbTrainValTrainCenter:StateMbTrainLinkSpeed], StateActive}) &&
        !is_local_side_up) return least;
    return wanted > least ? wanted : least;
  endfunction

  local function void take(lane_levels_s now);
    bit moves = now.clock_p != last.clock_p || now.clock_n != last.clock_n;
    follow_pattern(now, moves);
    if (has_last) begin
      judge_phases(now);
      judge_run(now, moves);
      judge_stop(now);
      judge_park(moves);
      judge_level(now);
      if (now.valid && !last.valid) judge_start();
    end
    ui_since_frame++;
    if (now.valid && !last.valid) ui_since_frame = 0;
    if (now.valid) begin
      postamble = postamble_ui();
      edges_pending = GROUP_UI / 2 + postamble + rest_of_group();
    end
    else if (edges_pending > 0) edges_pending--;
    last = now;
    has_last = 1;
  endfunction

  // Phase 2 of a quarter-rate clock follows phase 1 by one UI, and both have
  // the same level when parked. After a high park they fall together. At half
  // rate the two never have the same level, parked or not
  local function void judge_phases(lane_levels_s now);
    bit wanted = is_quarter_rate() ? last.clock_p : !now.clock_p;
    if (is_quarter_rate() && leaves_high_park(now)) return;
    if (now.clock_n != wanted)
      complain("clock_phases", $sformatf("TCKN at %0d, actual %0d", wanted,
                                         now.clock_n));
  endfunction

  local function bit leaves_high_park(lane_levels_s now);
    return !now.valid && edges_pending == 0 && last.clock_p && last.clock_n &&
           !now.clock_p && !now.clock_n;
  endfunction

  local function void judge_run(lane_levels_s now, bit moves);
    if (moves || !now.valid && edges_pending == 0 || rises_into_park(now)) return;
    if (now.valid || edges_pending > postamble)
      complain("clock_runs_in_burst", "an edge in every UI, actual none");
    else
      complain("clock_postamble", $sformatf(
          "%0d UI of clock after Valid, actual %0d", postamble,
          postamble - edges_pending));
  endfunction

  // After the postamble the clock rises only with the next burst
  local function void judge_stop(lane_levels_s now);
    if (now.valid || edges_pending > 0 || !now.clock_p || last.clock_p ||
        is_in_uneven_pattern || !has_to_stop()) return;
    complain("clock_gated", $sformatf(
        "a static clock from %0d UI after Valid on, %s %0d, group %0d",
        postamble, "actual a rise at", ui_since_frame + 1 - GROUP_UI,
        pattern_frames));
  endfunction

  // For a high park each phase stays high after its last rise, and its last
  // edge occurs with the low clock before the next burst
  local function bit rises_into_park(lane_levels_s now);
    return !now.valid && now.clock_p &&
           edges_pending <= (is_quarter_rate() ? QUARTER_RATE_CYCLE_UI / 2 : 1);
  endfunction

  // After a high park the clock is low for some time before it runs
  local function void judge_park(bit moves);
    if (!moves) begin
      still++;
      return;
    end
    if (is_low_before_start) begin
      is_low_before_start = 0;
      if (still + 1 > LOW_BEFORE_START_MOST)
        complain("clock_low_before_start", $sformatf(
            "at most %0d UI, actual %0d", LOW_BEFORE_START_MOST, still + 1));
    end else if (still >= STILL_IN_PARK) begin
      judging_log::note(get_name());
      parks_checked++;
      park_levels.push_back(last.clock_p);
      is_low_before_start = last.clock_p;
    end
    still = 0;
  endfunction

  // Software may disable the high park for all following bursts
  local function void judge_level(lane_levels_s now);
    if (control_vif.parks_clock_low && still >= STILL_IN_PARK && now.clock_p)
      complain("clock_parks_low", "a park at 0, actual 1");
  endfunction

  // At this point the remote is known to be still in ACTIVE, which the clock
  // alone doesn't show
  local function void judge_start();
    judging_log::note(get_name());
    bursts_checked++;
    is_reported.delete();
    judge_idle();
    if (state != StateActive) return;
    if (had_burst && (ui_since_frame + 1) % GROUP_UI != 0)
      complain("idle_is_whole_groups", $sformatf(
          "frames whole groups apart, actual %0d UI", ui_since_frame + 1));
    if (had_burst) foreach (park_levels[i]) judge_park_level(park_levels[i]);
    had_burst = 1;
    park_levels.delete();
  endfunction

  local function void judge_park_level(bit park_level);
    if (status.local_parameters.requests_running_clock)
      complain("clock_is_free_running", "a clock that never stops, actual a park");
    if (!control_vif.parks_clock_low && has_last_park &&
        last_park_level == park_level)
      complain("clock_parks_alternating", $sformatf("a park at %0d, actual %0d",
                                          !last_park_level, park_level));
    has_last_park = 1;
    last_park_level = park_level;
  endfunction

  local function void complain(string rule_id, string what);
    if (is_reported.exists(rule_id)) return;
    is_reported[rule_id] = 1;
    `uvm_error(rule_id, $sformatf("in %s at %s expected %s", state.name(),
                                  rate.name(), what))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("forwarded_clock_summary", $sformatf(
        "%0d bursts, %0d idles, %0d parks and %0d changes of the rate checked",
        bursts_checked, idles_checked, parks_checked, changes_checked),
        UVM_LOW)
  endfunction
endclass
