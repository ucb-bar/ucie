// Valid packets of the remote that the design doesn't need, derived from the
// wires and from the visible training step. The spec defines the handling only
// for vendor-defined packets, which are discarded. The design may log one of
// these packets as a fault, and no other packet
typedef enum int {
  StrayMessageNone,

  // 64 UI of the start pattern after the first message of SBINIT, sent by a
  // restarted remote
  StrayMessagePatternAfterMessage,

  // Lane repair of an Advanced Package and similar features, which this die
  // never offered
  StrayMessageUnsupportedPackage,

  // Response without a request of the design, or an undefined response
  StrayMessageRespWithoutReq,

  // Code or a value in MsgInfo that the spec doesn't define
  StrayMessageUndefined,

  // Message of a test that wasn't started, or a second start within a test
  StrayMessageTestOutOfOrder,

  // Request of a step that the design isn't in, or a repetition of a request
  // that already has its response. Only a lost or repeated message causes it
  StrayMessageStepOutOfOrder,

  // Next request of the step while the only response to the design's
  // request was a broken message. The remote can't detect this and continues
  StrayMessageReqAfterInvalidResp,

  // Second {SBINIT done req} before the design's response to the first one is
  // sent
  StrayMessageSecondDoneReq,

  // Same after the design's response, until the next SBINIT. Each side
  // sends one, so each additional one explains one report. done_copy_checker
  // checks the remaining effects
  StrayMessageDoneReqCopy,

  // Remote is in PHYRETRAIN as the design requested, but its response was
  // lost
  StrayMessageStartWithoutResp,

  // Request to leave LINKSPEED for REPAIR or a lower speed, although neither
  // die has announced an error there. The spec requires no report of it, so
  // each one allows one report and requires none
  StrayMessageExitWithoutError,

  // Actual response to a request, after a stray one arrived while the
  // request was still in transmission. The design can't distinguish them, so it
  // may log either of the two, but not both
  StrayMessageSecondResp,

  // Any other valid message in SBINIT, which `undue_message_checker` lists.
  // Each one explains one report
  StrayMessageUnexpectedInSbInit
} stray_message_e;

class stray_message_judge;
  // Steps of MBINIT and MBTRAIN, as written in the message names
  local static const training_state_e STEPS[string] = '{
    "MBINIT.PARAM": StateMbInitParam,
    "MBINIT.CAL": StateMbInitCal,
    "MBINIT.REPAIRCLK": StateMbInitRepairClk,
    "MBINIT.REPAIRVAL": StateMbInitRepairVal,
    "MBINIT.REVERSALMB": StateMbInitReversalMb,
    "MBINIT.REPAIRMB": StateMbInitRepairMb,
    "MBTRAIN.VALVREF": StateMbTrainValVref,
    "MBTRAIN.DATAVREF": StateMbTrainDataVref,
    "MBTRAIN.SPEEDIDLE": StateMbTrainSpeedIdle,
    "MBTRAIN.TXSELFCAL": StateMbTrainTxSelfCal,
    "MBTRAIN.RXCLKCAL": StateMbTrainRxClkCal,
    "MBTRAIN.VALTRAINCENTER": StateMbTrainValTrainCenter,
    "MBTRAIN.VALTRAINVREF": StateMbTrainValTrainVref,
    "MBTRAIN.DATATRAINCENTER1": StateMbTrainDataTrainCenter1,
    "MBTRAIN.DATATRAINVREF": StateMbTrainDataTrainVref,
    "MBTRAIN.RXDESKEW": StateMbTrainRxDeskew,
    "MBTRAIN.DATATRAINCENTER2": StateMbTrainDataTrainCenter2,
    "MBTRAIN.LINKSPEED": StateMbTrainLinkSpeed,
    "MBTRAIN.REPAIR": StateMbTrainRepair
  };

  message_spoiler spoiler;
  int unsigned open_requests[sideband_msg_e];

  local sideband_message_table messages = sideband_message_table::get();
  local bit has_received_message;
  local bit was_heard[sideband_msg_e];
  local logic [4:0] last_step;

  // Remote requested the end of SBINIT, and the design's response isn't
  // sent yet
  local bit is_done_open;
  local bit is_done_answered;
  local int unsigned copies_unreported;

  // One die requested the transition from LINKSPEED to PHYRETRAIN. Only the
  // response makes the transition an agreement, and the remote may then enter
  // the state first
  local bit is_retrain_requested;
  local bit is_retrain_agreed;

  // Design's own request for the transition. A remote whose response was
  // lost continues, and the design may log the one start request that arrives
  // in place of that response
  local bit has_local_request;
  local realtime local_request_time;
  local bit has_early_start;

  // Last request of a test, which never occurs twice in a row
  local sideband_msg_e last_of_test;

  // Running tests, by the side that requested them and the Transmitter that
  // sends. The remote's messages for a test of the design only follow its
  // response to the start
  local bit is_remote_sending;
  local bit is_remote_listening;
  local bit is_local_receiver_ready;

  // Design's request to end the count of a remote test is sent. The remote
  // responds to it before it requests the end of the test, so an earlier end
  // request is out of order. The design may log that one packet
  local bit is_count_open;

  // Die has sent {MBTRAIN.LINKSPEED error req} in this LINKSPEED
  local bit is_error_announced;

  // Time of the last response without a request, and the responses that
  // arrived while the matching request was in transmission
  local realtime last_early_resp[sideband_msg_e];
  local bit is_answered_early[sideband_msg_e];
  local bit has_early_resp;
  local bit is_early_resp_reported;

  // One broken message explains one report of the design. This ends with the
  // next valid message of its kind or with the next SBINIT
  local realtime last_strike;
  local bit is_over;
  local bit is_reported;
  local bit is_first_copy;

  function void forget();
    has_received_message = 0;
    open_requests.delete();
    forget_done_request();
    end_step();
  endfunction

  local function void forget_done_request();
    is_done_open = 0;
    is_done_answered = 0;
    copies_unreported = 0;
  endfunction

  local function void end_step();
    was_heard.delete();
    last_of_test = SidebandMsgUndefined;
    is_retrain_requested = 0;
    is_retrain_agreed = 0;
    has_local_request = 0;
    has_early_start = 0;
    is_remote_sending = 0;
    is_remote_listening = 0;
    is_local_receiver_ready = 0;
    is_count_open = 0;
    is_error_announced = 0;
    last_early_resp.delete();
    is_answered_early.delete();
    has_early_resp = 0;
    is_early_resp_reported = 0;
  endfunction

  function void note_step(logic [4:0] step);
    if (step !== last_step) end_step();
    last_step = step;
  endfunction

  function void note_local_start(sideband_packet t);
    if (messages.is_request(t.message)) open_requests[t.message]++;
    note_early_resp(t);
    if (t.message == SidebandMsgMbTrainLinkSpeedErrorReq) is_error_announced = 1;
    if (t.message == SidebandMsgSbInitDoneResp) begin
      is_done_answered |= is_done_open;
      is_done_open = 0;
    end
    if (t.message == SidebandMsgRxInitDToCTxCountDoneReq) is_count_open = 1;
    note_retrain(t.message);
    if (t.message == SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq) begin
      has_local_request = 1;
      local_request_time = t.start_time;
    end
    if (t.message inside {SidebandMsgEndRxInitDToCPointTestReq,
                          SidebandMsgEndRxInitDToCEyeSweepReq})
      is_local_receiver_ready = 0;
  endfunction

  local function void note_early_resp(sideband_packet request);
    foreach (last_early_resp[resp])
      if (messages.answers(resp, request.message) &&
          last_early_resp[resp] > request.start_time) begin
        is_answered_early[resp] = 1;
        has_early_resp = 1;
      end
  endfunction

  local function void note_retrain(sideband_msg_e message);
    if (message == SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq)
      is_retrain_requested = 1;
    if (message == SidebandMsgMbTrainLinkSpeedExitToPhyRetrainResp)
      is_retrain_agreed = 1;
  endfunction

  function stray_message_e judge(sideband_packet t);
    stray_message_e found = has_undefined_value(t) ? StrayMessageUndefined :
        find_unexpected_message(t);
    if (!t.is_clock_pattern && found == StrayMessageNone) note_good(t);
    message_spoiler::is_after_unexpected_message =
        is_counted(found) && is_message_corrupted() ||
        found inside {StrayMessageExitWithoutError, StrayMessageSecondResp};
    return found;
  endfunction

  local function void note_good(sideband_packet t);
    note_strike();
    if (t.message != spoiler.struck_message ||
        t.start_time < spoiler.struck_at) return;

    // For a repeated message the second copy is the fault
    if (is_first_copy) is_first_copy = 0;
    else is_over = 1;
  endfunction

  local function void note_strike();
    if (!spoiler.has_struck || spoiler.struck_at == last_strike) return;
    last_strike = spoiler.struck_at;
    is_over = 0;
    is_reported = 0;
    is_first_copy = spoiler.fault == MessageFaultRepeated || spoiler.is_sent_twice;
  endfunction

  function void end_allowance();
    note_strike();
    is_over = 1;
    forget_done_request();
  endfunction

  // Only the kinds that a broken message causes
  local function bit is_counted(stray_message_e unexpected_message);
    return unexpected_message inside {StrayMessageStepOutOfOrder, StrayMessageStartWithoutResp,
                         StrayMessageReqAfterInvalidResp};
  endfunction

  // For a report that a stray message explains. The valid message may have
  // arrived since, but it hadn't when the stray one arrived
  function bit takes_report(stray_message_e unexpected_message);
    if (unexpected_message == StrayMessageDoneReqCopy) begin
      if (copies_unreported == 0) return 0;
      copies_unreported--;
      return 1;
    end
    if (unexpected_message == StrayMessageRespWithoutReq)
      is_early_resp_reported |= has_early_resp;
    if (unexpected_message == StrayMessageSecondResp) begin
      if (is_early_resp_reported) return 0;
      is_early_resp_reported = 1;
      return 1;
    end
    if (!is_counted(unexpected_message)) return 1;
    if (is_reported) return 0;
    is_reported = 1;
    return 1;
  endfunction

  local function stray_message_e find_unexpected_message(sideband_packet t);
    stray_message_e found;
    if (t.is_clock_pattern)
      return has_received_message ? StrayMessagePatternAfterMessage : StrayMessageNone;
    has_received_message = 1;
    if (t.message == SidebandMsgUndefined)
      return t.destination[1:0] == 2'(SidebandLayerPhy) ? StrayMessageUndefined :
                                                      StrayMessageNone;
    if (t.message inside {SidebandMsgVendorDefined,
                          SidebandMsgVendorDefinedWithData}) return StrayMessageNone;

    // Remote may request sideband features only once the design's parameter
    // response confirms that both dies support them, and the design never
    // confirms this
    if (!messages.describe(t.message).in_scope ||
        t.message inside {SidebandMsgMbInitParamSbfeReq, SidebandMsgMbInitParamSbfeResp})
      return StrayMessageUnsupportedPackage;
    if (training_state_e'(last_step) == StateSbInit &&
        undue_message_checker::is_not_due(t)) return StrayMessageUnexpectedInSbInit;
    note_retrain(t.message);
    if (messages.is_response(t.message)) return judge_answer(t);
    if (t.message == SidebandMsgSbInitDoneReq) begin
      if (is_done_answered) begin
        copies_unreported++;
        return StrayMessageDoneReqCopy;
      end
      if (is_done_open) return StrayMessageSecondDoneReq;
      is_done_open = 1;
    end
    if (t.message == SidebandMsgPhyRetrainRetrainStartReq) return judge_retrain_start();
    if (t.message == SidebandMsgMbTrainLinkSpeedErrorReq) is_error_announced = 1;
    if (is_exit_without_error(t.message)) return StrayMessageExitWithoutError;
    found = judge_test(t.message);
    if (found == StrayMessageNone && is_out_of_step(t.message))
      found = StrayMessageStepOutOfOrder;
    if (found == StrayMessageNone && is_after_corrupted_answer(t))
      found = StrayMessageReqAfterInvalidResp;
    was_heard[t.message] = 1;
    return found;
  endfunction

  local function bit is_exit_without_error(sideband_msg_e message);
    return message inside {SidebandMsgMbTrainLinkSpeedExitToRepairReq,
                           SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq} &&
           training_state_e'(last_step) == StateMbTrainLinkSpeed &&
           !is_error_announced;
  endfunction

  local function stray_message_e judge_answer(sideband_packet t);
    if (t.message == SidebandMsgRxInitDToCTxCountDoneResp) is_count_open = 0;
    if (!messages.is_defined_info(t.message, t.message_info))
      return StrayMessageRespWithoutReq;
    foreach (open_requests[request])
      if (open_requests[request] > 0 && messages.answers(t.message, request))
      begin
        if (!t.is_stall()) open_requests[request]--;
        if (t.message inside {SidebandMsgStartRxInitDToCPointTestResp,
                              SidebandMsgStartRxInitDToCEyeSweepResp})
          is_local_receiver_ready = 1;
        if (!is_answered_early.exists(t.message)) return StrayMessageNone;
        is_answered_early.delete(t.message);
        return StrayMessageSecondResp;
      end
    last_early_resp[t.message] = $realtime;
    return StrayMessageRespWithoutReq;
  endfunction

  local function stray_message_e judge_test(sideband_msg_e message);
    bit is_expected = 1;
    if (message == last_of_test) return StrayMessageTestOutOfOrder;
    case (message)
      SidebandMsgStartTxInitDToCPointTestReq, SidebandMsgStartTxInitDToCEyeSweepReq,
      SidebandMsgStartRxInitDToCPointTestReq, SidebandMsgStartRxInitDToCEyeSweepReq:
      begin
        is_expected = !is_remote_sending && !is_remote_listening;
        if (!is_expected) return StrayMessageTestOutOfOrder;
        if (message inside {SidebandMsgStartTxInitDToCPointTestReq,
                            SidebandMsgStartTxInitDToCEyeSweepReq})
          is_remote_sending = 1;
        else is_remote_listening = 1;
      end
      SidebandMsgLfsrClearErrorReq:
        is_expected = is_remote_sending || is_local_receiver_ready;
      SidebandMsgTxInitDToCResultsReq: is_expected = is_remote_sending;
      SidebandMsgRxInitDToCTxCountDoneReq, SidebandMsgRxInitDToCResultsReq:
        is_expected = is_local_receiver_ready;
      SidebandMsgEndTxInitDToCPointTestReq, SidebandMsgEndTxInitDToCEyeSweepReq:
      begin
        is_expected = is_remote_sending;
        is_remote_sending = 0;
      end
      SidebandMsgEndRxInitDToCPointTestReq, SidebandMsgEndRxInitDToCEyeSweepReq:
      begin
        is_expected = is_remote_listening && !is_count_open;
        is_remote_listening = 0;
        is_count_open = 0;
      end
      default: return StrayMessageNone;
    endcase
    last_of_test = message;
    return is_expected ? StrayMessageNone : StrayMessageTestOutOfOrder;
  endfunction

  // From Active the remote may also enter PHYRETRAIN before the design
  local function stray_message_e judge_retrain_start();
    if (!is_message_corrupted() || is_retrain_agreed ||
        training_state_e'(last_step) inside {StatePhyRetrain, StateActive})
      return StrayMessageNone;
    if (!is_retrain_requested) return StrayMessageStepOutOfOrder;
    if (has_early_start || !has_local_request || spoiler.struck_at < local_request_time ||
        spoiler.struck_message != SidebandMsgMbTrainLinkSpeedExitToPhyRetrainResp)
      return StrayMessageNone;
    has_early_start = 1;
    return StrayMessageStartWithoutResp;
  endfunction

  local function bit is_message_corrupted();
    note_strike();
    return spoiler.has_struck && !spoiler.is_unreported && !is_over &&
           !is_reported;
  endfunction

  local function bit is_after_corrupted_answer(sideband_packet t);
    if (!messages.is_training_request(t.message) ||
        t.start_time <= spoiler.struck_at || !is_message_corrupted()) return 0;
    foreach (open_requests[request])
      if (open_requests[request] > 0 &&
          messages.answers(spoiler.struck_message, request)) return 1;
    return 0;
  endfunction

  local function bit is_out_of_step(sideband_msg_e message);
    string text = messages.describe(message).name;
    training_state_e local_side;
    if (!spoiler.has_struck || !messages.is_training_request(message) ||
        !find_step(text, local_side)) return 0;
    return (local_side != training_state_e'(last_step) || was_heard.exists(message)) &&
           is_message_corrupted();
  endfunction

  // Spec names a message after the step that it belongs to
  local function bit find_step(string text, output training_state_e step);
    for (int length = 0; length < text.len(); length++) begin
      if (text[length] != " ") continue;
      if (!STEPS.exists(text.substr(0, length - 1))) return 0;
      step = STEPS[text.substr(0, length - 1)];
      return 1;
    end
    return 0;
  endfunction
endclass
