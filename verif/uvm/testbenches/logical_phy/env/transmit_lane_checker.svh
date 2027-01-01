// Checks which Lanes the design drives, and which ones it holds low while no
// data is sent
class transmit_lane_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_packet #(sideband_packet, transmit_lane_checker) packet_imp;
  uvm_analysis_imp_event #(layer_event, transmit_lane_checker) event_imp;

  remote_link_status status;

  int unsigned bursts_checked;

  // Design is between a Domain Reset, TRAINERROR or its first sideband
  // pattern and the first use of the mainband. The remote may be in that phase
  // while the design still has the old link
  local bit is_before_mainband;
  local realtime silent_start_time;

  // Design responds to the end of a training in TRAINERROR, and needs a few
  // cycles to release its Lanes there. Without a response the status shows this
  localparam realtime CHANGE_TIME = 100ns;
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] PHYRETRAIN_CODE = 6;
  localparam logic [3:0] TRAINERROR_CODE = 7;
  local virtual control_if control_vif;

  // Design calibrates its own Transmitters in TXSELFCAL. It is certainly in
  // that state from its {Done req} until either die responds to the other
  local bit calibrates_itself;

  // Design may enter ACTIVE before the remote does. From then on the Track
  // checker checks the park level of Track
  local bit is_local_side_up;

  // Spec defines no time from the design's entry into PHYRETRAIN to a low
  // Track on the wire. driven_lanes_summary logs the longest one
  localparam realtime TIME_TO_LOW = 100ns;
  local realtime retrain_since;
  local realtime longest_to_low;

  // Remaining UI of the current frame
  local int unsigned frame_left;
  local bit was_valid;

  // Each state is reported once
  local training_state_e reported_state;
  local bit is_reported;

  `uvm_component_utils(transmit_lane_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern || t.message inside {
            SidebandMsgMbTrainTxSelfCalDoneResp, SidebandMsgTrainErrorEntryReq})
      calibrates_itself = 0;
    if (t.direction != SidebandDirectionToRemote) return;
    if (!t.is_clock_pattern && t.message == SidebandMsgMbTrainTxSelfCalDoneReq)
      calibrates_itself = 1;
    if (t.is_clock_pattern) is_before_mainband = 1;
    else if (t.message == SidebandMsgTrainErrorEntryResp) stop_responding();
    else if (t.message == SidebandMsgMbInitCalDoneReq) is_before_mainband = 0;
  endfunction

  local function void stop_responding();
    if (is_before_mainband) return;
    is_before_mainband = 1;
    silent_start_time = $realtime + CHANGE_TIME;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(control_vif.link_state);
        if (control_vif.link_state === PHYRETRAIN_CODE) retrain_since = $realtime;
      end
    join_none
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.link_state inside {RESET_CODE, TRAINERROR_CODE})
        stop_responding();
    end
  endtask

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) is_local_side_up = 0;
    if (t.kind == LayerEventResetEnded) is_before_mainband = 1;
    if (t.kind == LayerEventResetStarted || t.now.pl_trainerror) calibrates_itself = 0;
    if (t.kind == LayerEventStatusChanged)
      is_local_side_up = is_active(t.now.pl_state_sts);
  endfunction

  virtual function void write(mainband_slice t);
    if (status.state != reported_state) is_reported = 0;
    reported_state = status.state;
    if (is_before_mainband || calibrates_itself) begin
      if (t.drives != 0 && (calibrates_itself || t.start >= silent_start_time))
        complain("lanes_released", $sformatf("no Lane driven, actual %p",
                                         t.drives));
      return;
    end
    foreach (t.levels[ui]) begin
      if (t.drives.track && t.levels[ui].track && holds_track_low())
        judge_high(t.start + ui * t.unit_interval());
      take(t.levels[ui], t.drives);
    end
  endfunction

  // Level from before the design's entry into PHYRETRAIN isn't relevant
  local function void judge_high(realtime seen_at);
    if (control_vif.link_state !== PHYRETRAIN_CODE ||
        seen_at > retrain_since + TIME_TO_LOW)
      complain("track_held_low", "Track low, actual high");
    else if (seen_at - retrain_since > longest_to_low)
      longest_to_low = seen_at - retrain_since;
  endfunction

  local function void take(lane_levels_s now, lane_drives_s drives);
    bit has_valid = now.valid && drives.valid;
    if (has_valid && !was_valid) begin
      frame_left = GROUP_UI;
      if (has_known_width()) judge_width(drives.data);
    end
    if ((now.data & drives.data) != 0 &&
        (trains_valid() || frame_left == 0 && holds_data_low()))
      complain("data_held_low", $sformatf("data Lanes low, actual %04h",
                                        now.data & drives.data));
    if (frame_left > 0) frame_left--;
    was_valid = has_valid;
  endfunction

  local function void judge_width(lane_set_t driven);
    lane_set_t wanted = lanes_of(status.receive_map);
    judging_log::note(get_name());
    bursts_checked++;
    if (driven != wanted && (status.state == StateActive ||
                             driven != lanes_of(status.remote_transmit_map)))
      complain("active_lanes_match_width", $sformatf("Lanes %04h driven, actual %04h",
                                          wanted, driven));
  endfunction

  local function bit has_known_width();
    return status.state inside {[StateMbTrainValVref:StateMbTrainLinkSpeed], StateActive};
  endfunction

  local function bit trains_valid();
    return status.state inside {StateMbInitRepairVal, StateMbTrainValVref,
                                StateMbTrainValTrainCenter, StateMbTrainValTrainVref};
  endfunction

  // After a Retrain or before the end of LINKINIT the other die may be in
  // ACTIVE, where an idle Lane keeps its last level
  local function bit holds_data_low();
    return status.state inside {StateMbInitReversalMb, StateMbInitRepairMb,
                                [StateMbTrainValVref:StateMbTrainRepair]};
  endfunction

  // "Track, Data, and Valid Transmitters are held low" applies to a die in its
  // own PHYRETRAIN. While the design is still in ACTIVE it may be calibrating,
  // and track_checker checks Track in that case
  local function bit holds_track_low();
    if (control_vif.link_state === PHYRETRAIN_CODE) return 1;
    if (status.state == StateLinkInit && is_local_side_up) return 0;
    if (status.state == StatePhyRetrain && control_vif.link_state === ACTIVE_CODE)
      return 0;
    return status.state inside {StateMbInitReversalMb, StateMbInitRepairMb,
                                StateMbTrainValVref, StateMbTrainDataVref,
                                [StateMbTrainValTrainCenter:StateLinkInit], StatePhyRetrain};
  endfunction

  local function void complain(string rule_id, string what);
    if (is_reported) return;
    is_reported = 1;
    `uvm_error(rule_id, $sformatf("in %s expected %s", status.state.name(),
                                  what))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("driven_lanes_summary", $sformatf(
        "%0d bursts checked, Track low within %0t of PHYRETRAIN",
        bursts_checked, longest_to_low), UVM_LOW)
  endfunction
endclass
