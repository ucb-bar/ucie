// Checks the design's Transmitter in a test that the design requested
class transmit_test_responder extends remote_activity;
  bit trains_valid;
  bit needs_iterations;

  // Set in a tuning step, where the remote may report failing Lanes at a point
  bit may_find_marginal_lanes;
  local bit is_result_marginal;
  local lane_set_t marginal_lanes;

  localparam int unsigned ALL_PASS_BIT = 4;
  localparam int unsigned VALID_PASS_BIT = 5;

  `uvm_object_utils(transmit_test_responder)

  function new(string name = "");
    super.new(name);
  endfunction

  task run(sideband_packet start);
    pattern_settings settings = pattern_settings::from_message(
        start.message_info, start.data, trains_valid);
    sideband_packet packet;
    settings.scrambles_idle = choices.scrambles_idle;
    settings.fills_frames = 1;
    answer(start);
    forever begin
      messages.await({SidebandMsgLfsrClearErrorReq, SidebandMsgTxInitDToCResultsReq,
                      SidebandMsgEndTxInitDToCPointTestReq,
                      SidebandMsgEndTxInitDToCEyeSweepReq}, packet);
      case (packet.message)
        SidebandMsgLfsrClearErrorReq: begin
          receiver.judge.counts_valid = choices.counts_valid;
          receiver.start_judging(settings, needs_iterations);
          answer(packet);
        end
        SidebandMsgTxInitDToCResultsReq: begin
          receiver.finish_judging();
          draw_marginal_lanes();
          counted_errors::fails_valid_only =
              !receiver.judge.valid_passes() && !is_result_marginal &&
              receiver.judge.data_passes() == '1;
          answer(packet, results_info(), reported_lanes());
        end
        default: begin
          answer(packet);
          return;
        end
      endcase
    end
  endtask

  local function void draw_marginal_lanes();
    is_result_marginal = may_find_marginal_lanes && happens(choices.low_result_percent);
    marginal_lanes = lane_set_t'($urandom);
  endfunction

  local function bit [15:0] results_info();
    bit [15:0] info = '0;
    info[ALL_PASS_BIT] = receiver.judge.all_pass() &&
                         (!is_result_marginal || (marginal_lanes & receiver.judge.lanes) == 0);
    info[VALID_PASS_BIT] = receiver.judge.valid_passes();
    return info;
  endfunction

  // x8 module doesn't report the upper Lanes
  local function bit [63:0] reported_lanes();
    lane_set_t lanes = receiver.judge.data_passes();
    if (is_result_marginal) lanes &= ~marginal_lanes;
    if (choices.is_x8) lanes &= lanes_of(LaneMapLowerHalf);
    return 64'(lanes);
  endfunction
endclass
