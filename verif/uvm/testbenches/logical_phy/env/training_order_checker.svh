// The design requests the steps of the training one after the other, waits for
// each response, repeats no request, and changes its state only along the arcs
// of the spec. A step ends only after the last response of the design's test
class training_order_checker extends uvm_subscriber #(sideband_packet);
  message_spoiler spoiler;

  int unsigned requests_checked;
  int unsigned ends_after_tests;

  local training_state_e state = StateReset;
  local bit was_asked[sideband_msg_e];
  local sideband_msg_e open_request;
  local bit has_request_pending;

  // Design's own test, from the start request to the response to its end
  // request
  local bit has_open_test;
  local bit had_test;

  `uvm_component_utils(training_order_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote) enter(StateSbInit);
      return;
    end
    follow_test(t);
    if (t.message inside {SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp} ||
        abandons_request(t))
      has_request_pending = 0;
    else if (t.direction == SidebandDirectionToRemote) note_request(t.message);
    else if (has_request_pending && t.message == sideband_message_table::get()
             .response_to(open_request) && t.message_info != MESSAGE_STALL)
      has_request_pending = 0;
  endfunction

  local function void follow_test(sideband_packet t);
    if (t.message inside {SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp})
      has_open_test = 0;
    else if (t.direction == SidebandDirectionToRemote && t.message inside {
                 SidebandMsgStartTxInitDToCPointTestReq,
                 SidebandMsgStartTxInitDToCEyeSweepReq,
                 SidebandMsgStartRxInitDToCPointTestReq,
                 SidebandMsgStartRxInitDToCEyeSweepReq}) begin
      has_open_test = 1;
      had_test = 1;
    end else if (t.direction == SidebandDirectionFromRemote && t.message inside {
                     SidebandMsgEndTxInitDToCPointTestResp,
                     SidebandMsgEndTxInitDToCEyeSweepResp,
                     SidebandMsgEndRxInitDToCPointTestResp,
                     SidebandMsgEndRxInitDToCEyeSweepResp}) has_open_test = 0;
  endfunction

  local function void judge_step_end(sideband_msg_e message);
    if (!(message inside {
            SidebandMsgMbInitRepairMbEndReq, SidebandMsgMbTrainValVrefEndReq,
            SidebandMsgMbTrainDataVrefEndReq, SidebandMsgMbTrainValTrainCenterDoneReq,
            SidebandMsgMbTrainValTrainVrefDoneReq, SidebandMsgMbTrainDataTrainCenter1EndReq,
            SidebandMsgMbTrainDataTrainVrefEndReq, SidebandMsgMbTrainRxDeskewEndReq,
            SidebandMsgMbTrainDataTrainCenter2EndReq, SidebandMsgMbTrainLinkSpeedDoneReq}))
      return;
    if (had_test) ends_after_tests++;
    had_test = 0;
    if (has_open_test && !spoiler.disturbs_training)
      `uvm_error("test_ends_before_step", $sformatf(
          "expected the end of the design's own test before %s, actual none",
          message.name()))
  endfunction

  local function void note_request(sideband_msg_e message);
    training_state_e wanted;
    if (!find_state(message, wanted)) return;
    judge_step_end(message);
    judging_log::note(get_name());
    requests_checked++;
    if (has_request_pending && !spoiler.disturbs_training)
      `uvm_error("req_after_resp", $sformatf(
          "expected a response to %s first, actual %s", open_request.name(),
          message.name()))
    if (wanted != state) move_to(wanted, message);
    if (was_asked.exists(message) && !may_repeat(message) &&
        !spoiler.disturbs_training)
      `uvm_error("req_sent_once", $sformatf(
          "expected one %s in %s, actual another", message.name(),
          state.name()))
    was_asked[message] = 1;
    open_request = message;
    has_request_pending = 1;
  endfunction

  // Remote that found errors cancels the error-free exit that the design
  // requested. The remote's request may cross that of the design, so the
  // response to it counts as well
  local function bit abandons_request(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    if (t.direction == SidebandDirectionFromRemote ? messages.is_response(t.message) :
                                     messages.is_request(t.message)) return 0;
    case (t.message)
      SidebandMsgMbTrainLinkSpeedErrorReq, SidebandMsgMbTrainLinkSpeedErrorResp:
        return open_request == SidebandMsgMbTrainLinkSpeedDoneReq;
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeResp:
        return open_request inside {SidebandMsgMbTrainLinkSpeedDoneReq,
                                    SidebandMsgMbTrainLinkSpeedExitToRepairReq};
      SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq,
      SidebandMsgMbTrainLinkSpeedExitToPhyRetrainResp: return 1;
      default: return 0;
    endcase
  endfunction

  local function void move_to(training_state_e wanted,
                              sideband_msg_e message);
    if (!is_arc(state, wanted) && !spoiler.disturbs_training)
      `uvm_error("state_transition_legal", $sformatf(
          "expected a request of a state after %s, actual %s", state.name(),
          message.name()))
    enter(wanted);
  endfunction

  local function void enter(training_state_e next);
    state = next;
    if (next == StateSbInit) has_open_test = 0;
    had_test = 0;
    was_asked.delete();
    has_request_pending = 0;
  endfunction

  // Both depend on the result of a test, and there may be more than one test
  static function bit may_repeat(sideband_msg_e message);
    return message == SidebandMsgMbInitRepairMbApplyDegradeReq;
  endfunction

  // Tests belong to the state in which they run, so they aren't listed here
  static function bit find_state(sideband_msg_e message,
                                output training_state_e found);
    case (message)
      SidebandMsgSbInitDoneReq:               found = StateSbInit;
      SidebandMsgMbInitParamConfigurationReq: found = StateMbInitParam;
      SidebandMsgMbInitCalDoneReq:            found = StateMbInitCal;
      SidebandMsgMbInitRepairClkInitReq,
      SidebandMsgMbInitRepairClkResultReq,
      SidebandMsgMbInitRepairClkDoneReq:           found = StateMbInitRepairClk;
      SidebandMsgMbInitRepairValInitReq,
      SidebandMsgMbInitRepairValResultReq,
      SidebandMsgMbInitRepairValDoneReq:           found = StateMbInitRepairVal;
      SidebandMsgMbInitReversalMbInitReq,
      SidebandMsgMbInitReversalMbDoneReq:          found = StateMbInitReversalMb;
      SidebandMsgMbInitRepairMbStartReq,
      SidebandMsgMbInitRepairMbApplyDegradeReq,
      SidebandMsgMbInitRepairMbEndReq:             found = StateMbInitRepairMb;
      SidebandMsgMbTrainValVrefStartReq,
      SidebandMsgMbTrainValVrefEndReq:             found = StateMbTrainValVref;
      SidebandMsgMbTrainDataVrefStartReq,
      SidebandMsgMbTrainDataVrefEndReq:   found = StateMbTrainDataVref;
      SidebandMsgMbTrainSpeedIdleDoneReq: found = StateMbTrainSpeedIdle;
      SidebandMsgMbTrainTxSelfCalDoneReq: found = StateMbTrainTxSelfCal;
      SidebandMsgMbTrainRxClkCalStartReq,
      SidebandMsgMbTrainRxClkCalDoneReq:           found = StateMbTrainRxClkCal;
      SidebandMsgMbTrainValTrainCenterStartReq,
      SidebandMsgMbTrainValTrainCenterDoneReq:     found = StateMbTrainValTrainCenter;
      SidebandMsgMbTrainValTrainVrefStartReq,
      SidebandMsgMbTrainValTrainVrefDoneReq:       found = StateMbTrainValTrainVref;
      SidebandMsgMbTrainDataTrainCenter1StartReq,
      SidebandMsgMbTrainDataTrainCenter1EndReq:    found = StateMbTrainDataTrainCenter1;
      SidebandMsgMbTrainDataTrainVrefStartReq,
      SidebandMsgMbTrainDataTrainVrefEndReq:       found = StateMbTrainDataTrainVref;
      SidebandMsgMbTrainRxDeskewStartReq,
      SidebandMsgMbTrainRxDeskewEndReq:            found = StateMbTrainRxDeskew;
      SidebandMsgMbTrainDataTrainCenter2StartReq,
      SidebandMsgMbTrainDataTrainCenter2EndReq:    found = StateMbTrainDataTrainCenter2;
      SidebandMsgMbTrainLinkSpeedStartReq,
      SidebandMsgMbTrainLinkSpeedErrorReq,
      SidebandMsgMbTrainLinkSpeedExitToRepairReq,
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
      SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq,
      SidebandMsgMbTrainLinkSpeedDoneReq:          found = StateMbTrainLinkSpeed;
      SidebandMsgMbTrainRepairInitReq,
      SidebandMsgMbTrainRepairApplyDegradeReq,
      SidebandMsgMbTrainRepairEndReq:       found = StateMbTrainRepair;
      SidebandMsgPhyRetrainRetrainStartReq: found = StatePhyRetrain;
      default:                              return 0;
    endcase
    return 1;
  endfunction

  // From LINKSPEED a working link continues without a request, so a Retrain
  // follows in both cases
  local function bit is_arc(training_state_e from, training_state_e to);
    case (from)
      StateMbTrainLinkSpeed:
        return to inside {StateMbTrainSpeedIdle, StateMbTrainRepair, StatePhyRetrain};
      StateMbTrainRepair: return to == StateMbTrainTxSelfCal;
      StatePhyRetrain:
        return to inside {StateMbTrainTxSelfCal, StateMbTrainSpeedIdle, StateMbTrainRepair};
      default: return to == from.next();
    endcase
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("training_order_summary", $sformatf(
        "%0d requests checked, %0d ends of a step with a test",
        requests_checked, ends_after_tests), UVM_LOW)
  endfunction
endclass
