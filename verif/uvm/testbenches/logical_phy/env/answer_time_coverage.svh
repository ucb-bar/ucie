// Time from each training request to its response, or no response within about
// the time limit of a state
class answer_time_coverage extends uvm_subscriber #(sideband_packet);
  typedef enum int {
    RespTimeImmediate, RespTimeSoon, RespTimeSlow, RespTimeNearTimeout, RespTimeNever,
        RespTimeInterrupted
  } resp_time_e;

  // Response needs one packet and its gap even without any delay
  localparam realtime AT_ONCE_LIMIT = 200ns;
  localparam realtime SOON_LIMIT = 1us;

  // Shares of the time limit of a state
  localparam real CLOSE_SHARE = 0.75;
  localparam real NEVER_SHARE = 0.9;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  realtime residency_limit;

  local realtime request_time[sideband_direction_e][sideband_msg_e];

  // One side has ended the training, and no response is due after that
  local realtime abandoned_at;

  local virtual control_if control_vif;

  `uvm_component_utils(answer_time_coverage)

  // Requests of the Standard Package at up to 32 GT/s
  covergroup answers with function sample(sideband_msg_e message,
                                          sideband_direction_e direction,
                                          resp_time_e time_taken);
    option.per_instance = 1;
    option.comment = "LTSM-02, LTSM-25 a die may respond at any time";
    request: coverpoint message {
      bins test[] = {
        SidebandMsgStartTxInitDToCPointTestReq, SidebandMsgLfsrClearErrorReq,
        SidebandMsgTxInitDToCResultsReq, SidebandMsgEndTxInitDToCPointTestReq,
        SidebandMsgStartTxInitDToCEyeSweepReq, SidebandMsgEndTxInitDToCEyeSweepReq,
        SidebandMsgStartRxInitDToCPointTestReq, SidebandMsgRxInitDToCTxCountDoneReq,
        SidebandMsgEndRxInitDToCPointTestReq, SidebandMsgStartRxInitDToCEyeSweepReq,
        SidebandMsgRxInitDToCResultsReq, SidebandMsgEndRxInitDToCEyeSweepReq};
      bins initialization[] = {
        SidebandMsgSbInitDoneReq, SidebandMsgMbInitParamConfigurationReq,
        SidebandMsgMbInitCalDoneReq,
        SidebandMsgMbInitRepairClkInitReq, SidebandMsgMbInitRepairClkResultReq,
        SidebandMsgMbInitRepairClkDoneReq, SidebandMsgMbInitRepairValInitReq,
        SidebandMsgMbInitRepairValResultReq, SidebandMsgMbInitRepairValDoneReq,
        SidebandMsgMbInitReversalMbInitReq, SidebandMsgMbInitReversalMbClearErrorReq,
        SidebandMsgMbInitReversalMbResultReq, SidebandMsgMbInitReversalMbDoneReq,
        SidebandMsgMbInitRepairMbStartReq, SidebandMsgMbInitRepairMbApplyDegradeReq,
        SidebandMsgMbInitRepairMbEndReq};
      bins training[] = {
        SidebandMsgMbTrainValVrefStartReq, SidebandMsgMbTrainValVrefEndReq,
        SidebandMsgMbTrainDataVrefStartReq, SidebandMsgMbTrainDataVrefEndReq,
        SidebandMsgMbTrainSpeedIdleDoneReq, SidebandMsgMbTrainTxSelfCalDoneReq,
        SidebandMsgMbTrainRxClkCalStartReq, SidebandMsgMbTrainRxClkCalDoneReq,
        SidebandMsgMbTrainValTrainCenterStartReq, SidebandMsgMbTrainValTrainCenterDoneReq,
        SidebandMsgMbTrainValTrainVrefStartReq, SidebandMsgMbTrainValTrainVrefDoneReq,
        SidebandMsgMbTrainDataTrainCenter1StartReq, SidebandMsgMbTrainDataTrainCenter1EndReq,
        SidebandMsgMbTrainDataTrainVrefStartReq, SidebandMsgMbTrainDataTrainVrefEndReq,
        SidebandMsgMbTrainRxDeskewStartReq, SidebandMsgMbTrainRxDeskewEndReq,
        SidebandMsgMbTrainDataTrainCenter2StartReq, SidebandMsgMbTrainDataTrainCenter2EndReq,
        SidebandMsgMbTrainLinkSpeedStartReq, SidebandMsgMbTrainLinkSpeedDoneReq,
        SidebandMsgMbTrainLinkSpeedErrorReq, SidebandMsgMbTrainLinkSpeedExitToRepairReq,
        SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
        SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq, SidebandMsgMbTrainRepairInitReq,
        SidebandMsgMbTrainRepairApplyDegradeReq, SidebandMsgMbTrainRepairEndReq};
      bins link[] = {
        SidebandMsgPhyRetrainRetrainStartReq, SidebandMsgTrainErrorEntryReq,
        SidebandMsgRecalTrackPatternInitReq, SidebandMsgRecalTrackPatternDoneReq,
        SidebandMsgRecalTrackTxAdjustReq};
    }
    request_sent: coverpoint direction;
    answer_time: coverpoint time_taken {
      // Training ended for another reason, which isn't relevant here
      ignore_bins no_wait = {RespTimeInterrupted};
    }
    request_and_time: cross request, request_sent, answer_time;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    answers = new();
  endfunction

  virtual function void write(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    sideband_direction_e other =
        t.direction == SidebandDirectionToRemote ? SidebandDirectionFromRemote :
            SidebandDirectionToRemote;
    if (t.message == SidebandMsgTrainErrorEntryReq && !t.is_clock_pattern) abandon_handshake();
    if (t.is_clock_pattern) stop_waiting();
    else if (messages.is_training_request(t.message))
      request_time[t.direction][t.message] = $realtime;
    else if (messages.is_training_response(t.message) && !t.is_stall())
      note_answer(t.message, other);
  endfunction

  local function void note_answer(sideband_msg_e response,
                                  sideband_direction_e request_sent);
    foreach (request_time[request_sent][request])
      if (sideband_message_table::get().answers(response, request)) begin
        realtime waited = $realtime - request_time[request_sent][request];
        answers.sample(request, request_sent, grade(waited));
        request_time[request_sent].delete(request);
        return;
      end
  endfunction

  local function resp_time_e grade(realtime waited);
    if (waited < AT_ONCE_LIMIT) return RespTimeImmediate;
    if (waited < SOON_LIMIT) return RespTimeSoon;
    return waited < residency_limit * CLOSE_SHARE ? RespTimeSlow : RespTimeNearTimeout;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.link_state);
      if (control_vif.link_state inside {RESET_CODE, TRAINERROR_CODE}) abandon_handshake();
    end
  endtask

  local function void abandon_handshake();
    if (abandoned_at == 0) abandoned_at = $realtime;
  endfunction

  // New training has started, so no response follows. A request to end the
  // training is waited for separately
  local function void stop_waiting();
    foreach (request_time[request_sent])
      foreach (request_time[request_sent][request]) begin
        realtime recalibration_end_time = request == SidebandMsgTrainErrorEntryReq ||
                           abandoned_at == 0 ? $realtime : abandoned_at;
        answers.sample(request, request_sent,
                       recalibration_end_time - request_time[request_sent][request] >=
                       residency_limit * NEVER_SHARE ? RespTimeNever : RespTimeInterrupted);
      end
    request_time.delete();
    abandoned_at = 0;
  endfunction
endclass
