// Tests the remote's Receiver with patterns from the design's Transmitter
class receive_test_requester extends remote_activity;
  pattern_settings settings;
  bit is_sweep;

  // Set in a tuning step. A clock phase of the sweep may then be reported with
  // failing Lanes, or with passing Lanes whose errors together exceed the
  // threshold
  bit may_find_marginal_phase;
  typedef enum int {PhaseResultAsMeasured, PhaseResultLanesFail,
      PhaseResultOnlyAggregateFails} phase_result_e;
  local phase_result_e phase_result;
  local lane_set_t failing_lanes;

  bit all_pass;

  localparam int unsigned ALL_PASS_BIT = 4;
  localparam int unsigned VALID_PASS_BIT = 5;

  `uvm_object_utils(receive_test_requester)

  function new(string name = "");
    super.new(name);
  endfunction

  task run();
    sideband_packet packet;
    settings.fills_frames = 1;
    request(is_sweep ? SidebandMsgStartRxInitDToCEyeSweepReq
                     : SidebandMsgStartRxInitDToCPointTestReq,
            packet, settings.error_threshold, settings.to_data());
    do begin
      messages.await({SidebandMsgLfsrClearErrorReq, SidebandMsgRxInitDToCTxCountDoneReq,
                      SidebandMsgRxInitDToCResultsReq,
                      SidebandMsgRxInitDToCSweepDoneWithResults}, packet);
      serve(packet);
    end while (!(packet.message inside {
        SidebandMsgRxInitDToCTxCountDoneReq,
        SidebandMsgRxInitDToCSweepDoneWithResults}));
    request_plainly(is_sweep ? SidebandMsgEndRxInitDToCEyeSweepReq
                             : SidebandMsgEndRxInitDToCPointTestReq);
  endtask

  // Design sends the pattern, so the design clears the errors and reports
  // the end
  local task serve(sideband_packet packet);
    case (packet.message)
      SidebandMsgLfsrClearErrorReq: begin
        receiver.judge.counts_valid = choices.counts_valid;
        receiver.start_judging(settings, 0);
        answer(packet);
      end
      SidebandMsgRxInitDToCTxCountDoneReq: begin
        note_result();
        answer(packet);
      end
      SidebandMsgRxInitDToCResultsReq: begin
        note_result();
        draw_phase_result();
        answer(packet, results_info(), reported_lanes());
      end
      default: ;
    endcase
  endtask

  local function void note_result();
    receiver.finish_judging();
    all_pass = receiver.judge.all_pass();
  endfunction

  // Only the aggregate result can fail while each Lane passes, which requires a
  // test that counts the errors of all Lanes together
  local function void draw_phase_result();
    phase_result = PhaseResultAsMeasured;
    failing_lanes = '0;
    if (!may_find_marginal_phase || !happens(choices.low_result_percent)) return;
    if (settings.is_aggregate && $urandom_range(1))
      phase_result = PhaseResultOnlyAggregateFails;
    else begin
      phase_result = PhaseResultLanesFail;
      failing_lanes = lane_set_t'($urandom);
    end
  endfunction

  local function bit [15:0] results_info();
    bit [15:0] info = '0;
    info[ALL_PASS_BIT] = all_pass && phase_result != PhaseResultOnlyAggregateFails &&
                         (failing_lanes & receiver.judge.lanes) == 0;
    info[VALID_PASS_BIT] = receiver.judge.valid_passes();
    return info;
  endfunction

  local function bit [63:0] reported_lanes();
    lane_set_t lanes = receiver.judge.data_passes() & ~failing_lanes;
    if (choices.is_x8) lanes &= lanes_of(LaneMapLowerHalf);
    return 64'(lanes);
  endfunction
endclass
