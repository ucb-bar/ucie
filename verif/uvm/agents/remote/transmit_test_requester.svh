// Tests the remote's Transmitter against the design's Receiver, at one point or
// as a sweep
class transmit_test_requester extends remote_activity;
  pattern_settings settings;
  bit is_sweep;

  // Result of the last step that the design reported
  lane_set_t passing_lanes;
  bit valid_passes;
  bit all_pass;

  // Bit positions in MsgInfo of the result
  localparam int unsigned ALL_PASS_BIT = 4;
  localparam int unsigned VALID_PASS_BIT = 5;

  // Transmission time of the 64 bits of a request
  localparam int unsigned REQUEST_NS = 80;

  `uvm_object_utils(transmit_test_requester)

  function new(string name = "");
    super.new(name);
  endfunction

  task run();
    sideband_packet response;
    settings.fills_frames = choices.fills_frames;
    request(is_sweep ? SidebandMsgStartTxInitDToCEyeSweepReq
                     : SidebandMsgStartTxInitDToCPointTestReq,
            response, settings.error_threshold, settings.to_data());
    repeat (is_sweep ? choices.draw_step_count() : 1) run_step();
    request_plainly(is_sweep ? SidebandMsgEndTxInitDToCEyeSweepReq
                             : SidebandMsgEndTxInitDToCPointTestReq);
  endtask

  local task run_step();
    sideband_packet results;
    request_plainly(SidebandMsgLfsrClearErrorReq);
    transmitter.forget_pattern_ui();
    if (choices.early_request_ns > 0 && !settings.is_burst_mode &&
        status.state inside {[StateMbTrainValVref:StateMbTrainDataTrainCenter2]}) fork
      transmitter.send_pattern(settings);
      send_early_request(results);
    join
    else if (choices.runs_on_ns > 0 && !settings.is_burst_mode) fork
      transmitter.send_pattern(with_run_on());
      begin
        transmitter.wait_for_pattern_ui(settings.sent_ui());
        request(SidebandMsgTxInitDToCResultsReq, results);
      end
    join
    else begin
      transmitter.send_pattern(settings);
      request(SidebandMsgTxInitDToCResultsReq, results);
    end
    passing_lanes = results.data[DATA_LANES-1:0];
    all_pass = results.message_info[ALL_PASS_BIT];
    valid_passes = results.message_info[VALID_PASS_BIT];
  endtask

  // Pattern has reached its count when the request is sent, and it
  // continues afterwards
  local function pattern_settings with_run_on();
    pattern_settings longer;
    realtime frame_time =
        settings.frame_ui() * unit_interval_of(status.rate);
    $cast(longer, settings.clone());
    longer.burst_ui = 16'(settings.sent_ui() + settings.frame_ui() *
                          $rtoi(choices.runs_on_ns * 1ns / frame_time));
    return longer;
  endfunction

  // This violates the spec, which requires the complete pattern first. The last
  // bit of the request is sent this long before the end of the pattern
  local task send_early_request(output sideband_packet results);
    realtime pattern_time = settings.sent_ui() * unit_interval_of(status.rate);
    realtime lead_time = (choices.early_request_ns + REQUEST_NS) * 1ns;
    if (pattern_time > lead_time) #(pattern_time - lead_time);
    request(SidebandMsgTxInitDToCResultsReq, results);
  endtask
endclass
