// The design reports the widest set of Lanes that excludes all Lanes with
// errors at the remote, and keeps its width without errors. Four Lanes are
// allowed only for a link with an x8 module. No test precedes a REPAIR directly
// after a PHYRETRAIN out of Active, so there the Lane named by the local
// software is the bad one
class lane_code_checker extends uvm_subscriber #(sideband_packet);
  remote_link_status status;

  // Width that the local software requests, which may also exclude good Lanes
  lane_map_e target_width = LaneMapAll;
  message_spoiler spoiler;

  int unsigned codes_checked;
  int unsigned codes_after_retrain;
  int unsigned codes_after_retest;

  // These apply to the local code directly after PHYRETRAIN. They show whether
  // the local test changed it, whether that test failed Lanes in use, and
  // whether the local software named a Lane
  bit is_narrowed_by_test;
  bit has_failed_lanes;
  bit has_named_lane;

  // Last result, and whether it is from this state
  local lane_set_t passing;
  local bit has_result;
  localparam logic [3:0] MBINIT_CODE = 2;
  localparam logic [3:0] MBTRAIN_CODE = 3;
  localparam logic [3:0] PHYRETRAIN_CODE = 6;

  // Lane named by the local software when the design requested the Retrain
  local virtual control_if control_vif;
  local bit names_lane;
  local int unsigned named_lane;

  // Training returned from LINKSPEED to PHYRETRAIN with a result of the
  // local test
  local bit has_retested;

  // State of the current REPAIR, in this order
  // - Die has reported no width
  // - Remote has responded to the code of the design
  // - Design has responded to the remote
  local bit has_lost_width;
  local bit has_heard_answer;
  local bit has_answered;
  local int unsigned losses_judged;

  // Codes of the remote that arrived after its response, without and with a
  // width
  int unsigned late_codes[2];

  // Used by the injected faults that request the end regardless
  static realtime width_lost_at;
  static realtime width_awaited_since;

  `uvm_component_utils(lane_code_checker)

  covergroup codes with function sample(bit [2:0] code, bit is_local_x8_mode,
                                        bit is_remote_x8, bit is_in_repair);
    option.per_instance = 1;
    option.comment = "Lane map codes of the design, and which die is x8";
    code_sent: coverpoint code {bins codes[] = {[0:5]};}
    x8_offered_by: coverpoint {is_local_x8_mode, is_remote_x8} {
      bins nobody = {2'b00};
      bins remote = {2'b01};
      bins local_side = {2'b10};
      bins both = {2'b11};
    }
    sent_in_repair: coverpoint is_in_repair;
    four_lanes: cross code_sent, x8_offered_by, sent_in_repair {
      ignore_bins others = !binsof(code_sent) intersect {[4:5]};
      ignore_bins not_x8 = binsof(code_sent) intersect {[4:5]} &&
                            binsof(x8_offered_by.nobody);
    }
  endgroup

  // Only after a test can no width remain
  covergroup repairs_after_retrain with function sample(bit [2:0] code,
                                                        bit is_behind_test);
    option.per_instance = 1;
    option.comment = "Lane map codes of the design directly after PHYRETRAIN";
    code_sent: coverpoint code {bins codes[] = {[0:5]};}
    behind_test: coverpoint is_behind_test;
    both: cross code_sent, behind_test {
      ignore_bins no_test = binsof(code_sent) intersect {0} &&
                            binsof(behind_test) intersect {0};
    }
  endgroup

  covergroup repair_orders with function sample(bit is_behind_answer,
                                                bit has_width);
    option.per_instance = 1;
    option.comment = "code of the remote in REPAIR and its response";
    behind_answer: coverpoint is_behind_answer;
    width_left: coverpoint has_width;
    both: cross behind_answer, width_left;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    codes = new();
    repair_orders = new();
    repairs_after_retrain = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  // Test result is valid only within its training
  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.cb);
      if (!(control_vif.cb.link_state inside {MBINIT_CODE, MBTRAIN_CODE,
                                          PHYRETRAIN_CODE})) has_result = 0;
    end
  endtask

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) return;
    follow_repair(t);
    if (t.direction == SidebandDirectionToRemote &&
        t.message == SidebandMsgPhyRetrainRetrainStartReq)
    begin
      names_lane = control_vif.is_runtime_test_busy === 1 &&
                   control_vif.requests_repair === 1;
      named_lane = control_vif.repair_lane;
      has_retested = has_result;
    end
    if (t.direction == SidebandDirectionToRemote &&
        t.message == SidebandMsgMbTrainRepairApplyDegradeReq &&
        status.last_state == StatePhyRetrain) judge_after_retrain(t);
    if (t.direction == SidebandDirectionFromRemote && t.message == SidebandMsgTxInitDToCResultsResp)
    begin
      passing = t.data[DATA_LANES-1:0];
      has_result = 1;
    end
    if (t.direction == SidebandDirectionToRemote && t.message inside {
          SidebandMsgMbInitRepairMbStartReq, SidebandMsgMbTrainLinkSpeedStartReq})
      has_result = 0;
    if (t.direction == SidebandDirectionToRemote && t.message inside {
          SidebandMsgMbInitRepairMbApplyDegradeReq, SidebandMsgMbTrainRepairApplyDegradeReq})
      judge_four_lanes(t);
    if (t.direction == SidebandDirectionToRemote && is_judged(t.message)) judge(t);
  endfunction

  // Applies regardless of the preceding test, also after a Retrain
  local function void judge_four_lanes(sideband_packet t);
    lane_map_e named = lane_map_e'(t.message_info[2:0]);
    bit needs_x8 = named inside {LaneMapLowerQuarter, LaneMapSecondQuarter};
    if (needs_x8 && !status.is_x8()) begin
      `uvm_error("four_lanes_need_x8_mode", $sformatf(
          "in %s expected no code for four Lanes as no die is x8, actual %s",
          status.state.name(), named.name()))
      return;
    end
    codes.sample(t.message_info[2:0], status.remote_parameters.is_x8,
                 status.local_parameters.is_x8,
                 t.message == SidebandMsgMbTrainRepairApplyDegradeReq);
  endfunction

  // After a Retrain that enters the repair directly, no test preceded the
  // report
  local function bit is_judged(sideband_msg_e message);
    return message == SidebandMsgMbInitRepairMbApplyDegradeReq ||
           message == SidebandMsgMbTrainRepairApplyDegradeReq &&
           status.last_state == StateMbTrainLinkSpeed;
  endfunction

  local function void judge(sideband_packet t);
    lane_map_e named = status.read_map(t.message_info[2:0]);

    // Report on Lanes that the remote had disabled isn't conclusive
    lane_map_e wanted = map_of_working_lanes(
        passing & lanes_of(status.receive_map) & lanes_of(target_width),
        status.remote_transmit_map,
        status.is_x8());
    if (spoiler.disturbs_training) return;
    judging_log::note(get_name());
    codes_checked++;
    if (!has_result) begin
      `uvm_error("lane_code_matches_test", $sformatf(
          "in %s expected a test before the code %s, actual none",
          status.state.name(), named.name()))
      return;
    end
    if (named != wanted)
      `uvm_error("lane_code_matches_test", $sformatf(
          "in %s expected %s from good Lanes %04h, actual %s",
          status.state.name(), wanted.name(), passing, named.name()))
  endfunction

  // "The UCIe Module must send the {MBTRAIN.REPAIR apply degrade req} sideband
  // message, indicating the functional Lanes on its Transmitter". After a test
  // in LINKSPEED these are the Lanes that passed it. Without a test and without
  // a Lane named by the local software the remote requested the repair, and all
  // local Lanes are good
  local function void judge_after_retrain(sideband_packet t);
    lane_map_e named = status.read_map(t.message_info[2:0]);
    lane_set_t working = '1;
    lane_map_e wanted;
    lane_map_e untested;
    if (has_retested)
      working = lanes_of(status.receive_map) & lanes_of(target_width);
    has_failed_lanes = has_retested && (working & ~passing) != 0;
    if (names_lane) working[named_lane] = 0;
    untested = map_of_working_lanes(working, status.remote_transmit_map,
                                    status.is_x8());
    if (has_retested) working &= passing;
    wanted = map_of_working_lanes(working, status.remote_transmit_map,
                                  status.is_x8());
    is_narrowed_by_test = wanted != untested;
    has_named_lane = names_lane;
    if (spoiler.disturbs_training) return;
    judging_log::note(get_name());
    codes_after_retrain++;
    codes_after_retest += 32'(has_retested);
    repairs_after_retrain.sample(t.message_info[2:0], has_retested);
    if (named != wanted)
      `uvm_error("lane_code_matches_repair", $sformatf(
          {"after PHYRETRAIN expected %s as software named %s and the test ",
           "%s, actual %s"},
          wanted.name(),
          names_lane ? $sformatf("Lane %0d", named_lane) : "no Lane",
          has_retested ? $sformatf("passed %04h", passing) : "wasn't run",
          named.name()))
  endfunction

  // Design "proceeds to Step 3 if a degrade is possible or if all Lanes are
  // functional", and only after its own response. Each die reports its width
  // once in a REPAIR, so no later message can permit the end again
  local function void follow_repair(sideband_packet t);
    bit is_ours = t.direction == SidebandDirectionToRemote;
    case (t.message)
      SidebandMsgMbTrainRepairInitReq: if (is_ours) begin
        has_lost_width = 0;
        has_heard_answer = 0;
        has_answered = 0;
        width_awaited_since = 0;
      end
      SidebandMsgMbTrainRepairApplyDegradeReq: begin
        bit has_width = t.message_info[2:0] != 0;
        if (!is_ours) begin
          repair_orders.sample(has_heard_answer, has_width);
          if (has_heard_answer) late_codes[has_width]++;
          width_awaited_since = 0;
        end
        if (!has_width) begin
          has_lost_width = 1;
          width_lost_at = $realtime;
          losses_judged++;
        end
      end
      SidebandMsgMbTrainRepairApplyDegradeResp:
        if (is_ours) has_answered = 1;
        else begin
          has_heard_answer = 1;
          if (!has_answered) width_awaited_since = $realtime;
        end
      SidebandMsgMbTrainRepairEndReq:
        if (is_ours && !spoiler.disturbs_training) begin
          if (has_lost_width)
            `uvm_error("repair_ends_with_width",
                       "expected no {MBTRAIN.REPAIR end req} without a width")
          if (!has_answered)
            `uvm_error("repair_ends_behind_answer", {
                "expected {MBTRAIN.REPAIR apply degrade resp} before ",
                "{MBTRAIN.REPAIR end req}, actual none"})
        end
      default: ;
    endcase
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("lane_codes_summary", $sformatf(
        {"%0d checked, %0d directly after PHYRETRAIN, %0d of them after a ",
         "test. REPAIR: %0d without a width, late codes %0d without, %0d ",
         "with one"}, codes_checked, codes_after_retrain, codes_after_retest,
        losses_judged, late_codes[0], late_codes[1]), UVM_LOW)
  endfunction
endclass
