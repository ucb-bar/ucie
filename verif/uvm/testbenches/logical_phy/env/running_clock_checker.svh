// Requirements of the remote for the calibration of its clock path. The
// forwarded clock and Track run from the design's response to {MBTRAIN.RXCLKCAL
// start req} until the remote has finished. A remote that requested a
// free-running clock keeps the clock for the remainder of the training.
// `forwarded_clock_checker` has the rule for Active
class running_clock_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_packet #(sideband_packet, running_clock_checker) packet_imp;
  uvm_analysis_imp_event #(layer_event, running_clock_checker) event_imp;

  remote_link_status status;
  local virtual control_if control_vif;

  typedef enum int {
    StateVisitFirst, StateVisitAfterSpeedDegrade, StateVisitAfterRepair, StateVisitAfterRetrain
  } state_visit_e;

  // Design may end the training before the corresponding message is sent
  localparam realtime END_NOTICE = 500ns;

  local lane_motion clock;
  local lane_motion track;
  local bit calibrates;
  local bit runs_free;
  local bit is_ending;
  local bit is_reported[string];
  local int unsigned ends_seen;
  local state_visit_e visit;
  int unsigned calibrations_judged;
  int unsigned clocks_ran_before;

  `uvm_component_utils(running_clock_checker)

  covergroup calibrations with function sample(bit requests_running_clock,
                                               state_visit_e visit,
                                               bit is_clock_running);
    option.per_instance = 1;
    option.comment = "MBTRAIN.RXCLKCAL in both clock modes, first and later";
    mode: coverpoint requests_running_clock;
    entry: coverpoint visit;
    mode_and_entry: cross mode, entry;

    // SPEEDIDLE and PHYRETRAIN hold the clock low, so a running clock isn't
    // expected here
    ran_before: coverpoint is_clock_running;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
    clock = lane_motion::type_id::create("clock");
    track = lane_motion::type_id::create("track");
    calibrations = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  // Response that was queued may still be sent after {TRAINERROR Entry req}
  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) begin
      is_ending = 0;
      visit = StateVisitFirst;
    end else if (t.message == SidebandMsgTrainErrorEntryReq) is_ending = 1;
    if (ends_training(t)) end_training();
    note_way_back(t);

    // Last bit may be sent just after a reset is asserted, see
    // reset_time_checker. Such a message starts nothing
    if (is_ending || t.is_clock_pattern || control_vif.reset === 1) return;
    if (t.direction == SidebandDirectionFromRemote) note_request(t);
    else if (t.message == SidebandMsgMbTrainRxClkCalStartResp) judge_start();
  endfunction

  local function bit ends_training(sideband_packet t);
    return t.is_clock_pattern || t.message inside {
        SidebandMsgTrainErrorEntryReq, SidebandMsgPhyRetrainRetrainStartReq,
        SidebandMsgMbTrainLinkSpeedErrorReq, SidebandMsgMbTrainLinkSpeedExitToRepairReq,
        SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
        SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq};
  endfunction

  local function void note_way_back(sideband_packet t);
    if (t.is_clock_pattern) return;
    case (t.message)
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq: visit = StateVisitAfterSpeedDegrade;
      SidebandMsgMbTrainLinkSpeedExitToRepairReq:       visit = StateVisitAfterRepair;
      SidebandMsgPhyRetrainRetrainStartReq:             visit = StateVisitAfterRetrain;
      default:                                          ;
    endcase
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) end_training();
    if (t.kind == LayerEventStatusChanged && t.now.pl_state_sts == StatusActive)
      runs_free = 0;
  endfunction

  local function void end_training();
    calibrates = 0;
    runs_free = 0;
    judging_log::note(get_name());
    ends_seen++;
  endfunction

  local function void note_request(sideband_packet t);
    if (t.message == SidebandMsgMbTrainRxClkCalStartReq) begin
      calibrations.sample(status.local_parameters.requests_running_clock, visit,
                          !clock.is_still());
      if (!clock.is_still()) clocks_ran_before++;
    end
    if (t.message != SidebandMsgMbTrainRxClkCalDoneReq || !calibrates) return;
    judge_silence();
    calibrates = 0;
    runs_free = status.local_parameters.requests_running_clock;
  endfunction

  local function void judge_start();
    judging_log::note(get_name());
    calibrations_judged++;
    calibrates = 1;
    is_reported.delete();
    judge_silence();
  endfunction

  virtual function void write(mainband_slice t);
    if (t.drives.clock) clock.start_word(t);
    if (t.drives.track) track.start_word(t);
    foreach (t.levels[ui]) begin
      realtime start = t.start + ui * t.unit_interval();
      if (t.drives.clock)
        clock.take(t.levels[ui].clock_p, start, t.unit_interval());
      if (t.drives.track)
        track.take(t.levels[ui].track, start, t.unit_interval());
      judge_silence();
    end
  endfunction

  local function void judge_silence();
    if (calibrates && clock.is_still()) complain("clock_runs_in_calibration");
    if (calibrates && track.is_still()) complain("track_runs_in_calibration");
    if (runs_free && clock.is_still()) complain("clock_is_free_running");
  endfunction

  local function void complain(string rule_id);
    int unsigned ends_before = ends_seen;
    realtime found_at = $realtime;
    if (is_reported.exists(rule_id)) return;
    is_reported[rule_id] = 1;
    fork
      begin
        #(END_NOTICE);
        if (ends_seen == ends_before)
          `uvm_error(rule_id, $sformatf(
              "expected a move in every UI at %0t, actual a still Lane",
              found_at))
      end
    join_none
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("running_clock_summary", $sformatf(
        "%0d calibrations checked, the clock ran before %0d of them",
        calibrations_judged, clocks_ran_before), UVM_LOW)
  endfunction
endclass
