// From the test of Valid on the design drives data and the clock, and from the
// test of the Lane order on also Valid and Track, except while it calibrates.
// In LINKINIT and PHYRETRAIN data and Valid are also low. The design changes
// its state with messages, so each interval starts once they are complete and
// ends with the first relevant one
class held_lane_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_state #(training_state_e, held_lane_checker) state_imp;
  uvm_analysis_imp_packet #(sideband_packet, held_lane_checker) packet_imp;
  uvm_analysis_imp_event #(layer_event, held_lane_checker) event_imp;

  remote_link_status status;

  // Lanes that the local software requested to be stuck
  lane_set_t injected_lanes;

  // Design reacts to a message within a few cycles. A Lane that the design
  // releases at the end of the link may be sampled before the end is visible,
  // so a report is delayed by the same time
  localparam realtime CHANGE_TIME = 100ns;

  local virtual control_if control_vif;

  local bit is_driving;

  // In the test of Valid its Transmitter is off between the patterns, and the
  // spec doesn't define the state of Track
  local bit is_testing_valid;
  local realtime driving_from;
  local bit is_holding;
  local realtime holding_from;
  local int unsigned stretch;

  // 1 if the design is or may be in ACTIVE, where a terminated link releases
  // data and Track
  local bit may_be_up;

  // Messages of both directions that end the current state of the design
  local bit has_request;
  local bit has_answer;
  local bit has_local_response_sent;
  local bit keeps_driving;

  local bit is_reported[string];
  int unsigned groups_judged;
  int unsigned holds_judged;

  `uvm_component_utils(held_lane_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    state_imp = new("state_imp", this);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  local function void start_driving();
    is_driving = 1;
    driving_from = $realtime + CHANGE_TIME;
    is_reported.delete();
  endfunction

  local function void stop_driving();
    is_driving = 0;
    is_holding = 0;
    stretch++;
  endfunction

  local function void start_holding(realtime change_time);
    is_holding = 1;
    holding_from = $realtime + change_time;
    judging_log::note(get_name());
    holds_judged++;
    is_reported.delete();
  endfunction

  virtual function void write_state(training_state_e t);
    if (t == StateLinkInit) start_holding(CHANGE_TIME);
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted || t.now.pl_trainerror === 1 ||
        t.kind == LayerEventStatusChanged && is_link_down(t.now.pl_state_sts))
      end_link();
    else if (t.kind == LayerEventStatusChanged && is_active(t.now.pl_state_sts)) begin
      is_holding = 0;
      may_be_up = 1;
    end
  endfunction

  local function void end_link();
    stop_driving();
    may_be_up = 0;
    forget_messages();
  endfunction

  local function void forget_messages();
    has_request = 0;
    has_answer = 0;
    has_local_response_sent = 0;
  endfunction

  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote) end_link();
      return;
    end
    case (t.message)
      SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp: end_link();
      SidebandMsgMbInitRepairClkDoneResp, SidebandMsgMbInitRepairValDoneResp,
      SidebandMsgMbTrainTxSelfCalDoneResp: note_entry(t);
      SidebandMsgMbTrainSpeedIdleDoneReq, SidebandMsgMbTrainSpeedIdleDoneResp,
      SidebandMsgMbTrainRepairEndReq, SidebandMsgMbTrainRepairEndResp:
        note_exit(t);

      // No Lane remains that the design could drive
      SidebandMsgMbInitRepairMbApplyDegradeReq, SidebandMsgMbTrainRepairApplyDegradeReq:
        if (t.direction == SidebandDirectionToRemote && t.message_info[2:0] == LaneMapNone)
          stop_driving();
      SidebandMsgPhyRetrainRetrainStartReq, SidebandMsgPhyRetrainRetrainStartResp: begin
        if (t.direction == SidebandDirectionToRemote &&
            t.message == SidebandMsgPhyRetrainRetrainStartReq) begin
          may_be_up = 0;
          start_holding(0);
        end
        note_exit(t);
      end
      default: ;
    endcase
  endfunction

  // Design continues once it has sent and received the response
  local function void note_entry(sideband_packet t);
    if (t.direction == SidebandDirectionToRemote) has_local_response_sent = 1;
    else has_answer = 1;
    if (!has_local_response_sent || !has_answer) return;
    forget_messages();
    is_testing_valid = t.message == SidebandMsgMbInitRepairClkDoneResp;
    start_driving();
  endfunction

  // Design's own response may have been sent long before it is reported
  // here as a complete packet
  local function void note_exit(sideband_packet t);
    if (t.direction != SidebandDirectionFromRemote) return;
    if (t.message inside {SidebandMsgMbTrainSpeedIdleDoneReq, SidebandMsgMbTrainRepairEndReq,
                          SidebandMsgPhyRetrainRetrainStartReq})
      has_request = 1;
    else begin
      has_answer = 1;

      // Repair or a lower rate after a Retrain keeps the Lanes enabled
      keeps_driving = t.message == SidebandMsgPhyRetrainRetrainStartResp &&
          t.message_info[2:0] != RetrainEncodingTxSelfCal;
    end
    if (!has_request || !has_answer) return;
    forget_messages();
    is_holding = 0;

    // Design can't detect the end before the remote's messages are
    // complete, so errors before that time still count
    if (!keeps_driving) is_driving = 0;
  endfunction

  virtual function void write(mainband_slice t);
    if (is_driving && t.start >= driving_from) judge_drives(t.drives);
    if (is_holding && t.start >= holding_from)
      foreach (t.levels[ui]) judge_hold(t.levels[ui], t.drives);
  endfunction

  local function void judge_drives(lane_drives_s drives);
    bit may_release_lanes = may_be_up && control_vif.is_remote_terminated;
    judging_log::note(get_name());
    groups_judged++;
    if (!drives.clock) complain("clock_driven", "the clock driven");
    if (!drives.valid && !is_testing_valid)
      complain("valid_driven", "Valid driven");
    if (may_release_lanes) return;
    if (!drives.track && !is_testing_valid)
      complain("track_enabled", "Track driven");
    if ((wanted_lanes() & ~drives.data) != 0 ||
        $countones(drives.data) < QUARTER_LANES)
      complain("data_driven", $sformatf(
          "Lanes %04h driven, actual %04h", wanted_lanes(), drives.data));
  endfunction

  // The two dies change the width at slightly different times, and a remote
  // that lost its power has no valid width
  local function lane_set_t wanted_lanes();
    if (is_testing_valid)
      return status.is_x8() ? lanes_of(LaneMapLowerHalf) : '1;
    if (!(status.state inside {[StateMbInitReversalMb:StatePhyRetrain]}) ||
        status.state inside {StateMbInitRepairMb, StateMbTrainRepair}) return '0;
    return lanes_of(status.receive_map) & lanes_of(status.remote_transmit_map);
  endfunction

  local function void judge_hold(lane_levels_s now, lane_drives_s drives);
    lane_set_t high = now.data & drives.data & ~injected_lanes;
    if (high != 0)
      complain("data_low_while_idle", $sformatf("data low, actual %04h", high));
    if (now.valid && drives.valid) complain("valid_low_while_idle", "Valid low");
  endfunction

  local function void complain(string rule_id, string what);
    training_state_e state = status.state;
    if (is_reported.exists(rule_id)) return;
    is_reported[rule_id] = 1;
    fork
      begin
        automatic int unsigned seen_in = stretch;
        automatic realtime seen_at = $realtime;
        #(CHANGE_TIME);
        if (seen_in == stretch)
          `uvm_error(rule_id, $sformatf(
              "with the remote in %s expected %s, at %0t", state.name(), what,
              seen_at))
      end
    join_none
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("constant_lanes", $sformatf(
        "%0d groups checked as driven, %0d idle intervals", groups_judged,
        holds_judged), UVM_LOW)
  endfunction
endclass
