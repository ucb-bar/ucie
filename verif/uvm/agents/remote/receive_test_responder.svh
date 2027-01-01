// Sends the patterns for a test of the design's Receiver
class receive_test_responder extends remote_activity;
  bit trains_valid;

  // Edges that the remote reports to the design after a sweep
  bit [7:0] left_edge;
  bit [7:0] right_edge;

  // Two consecutive results always differ
  localparam bit [7:0] EDGE_STEP = 8'h35;

  `uvm_object_utils(receive_test_responder)

  function new(string name = "");
    super.new(name);
  endfunction

  task run(sideband_packet start);
    pattern_settings settings = pattern_settings::from_message(
        start.message_info, start.data, trains_valid);
    bit is_sweep = start.message == SidebandMsgStartRxInitDToCEyeSweepReq;
    settings.scrambles_idle = choices.scrambles_idle;
    settings.fills_frames = choices.fills_frames;
    answer(start);
    if (is_sweep) sweep(settings);
    else begin
      request_plainly(SidebandMsgLfsrClearErrorReq);
      transmitter.send_pattern(settings);
      request_plainly(SidebandMsgRxInitDToCTxCountDoneReq);
    end
    await_and_answer(is_sweep ? SidebandMsgEndRxInitDToCEyeSweepReq
                              : SidebandMsgEndRxInitDToCPointTestReq);
  endtask

  local task sweep(pattern_settings settings);
    repeat (choices.draw_step_count()) begin
      request_plainly(SidebandMsgLfsrClearErrorReq);
      transmitter.send_pattern(settings);
      request_plainly(SidebandMsgRxInitDToCResultsReq);
    end
    wait_for(choices.request_delay);
    left_edge += EDGE_STEP;
    right_edge += 2 * EDGE_STEP;
    messages.send(SidebandMsgRxInitDToCSweepDoneWithResults, 0,
                  {right_edge, left_edge});
  endtask
endclass
