// Number of errors in a test relative to its threshold, per comparison mode
class comparison_coverage extends uvm_subscriber #(sideband_packet);
  remote_link_status status;
  counted_errors counted;
  channel_faults wires;
  test_error_planner tests;
  lane_set_t masked_lanes;

  `uvm_component_utils(comparison_coverage)

  covergroup comparisons with function sample(bit is_aggregate,
                                              bit has_failed_lane,
                                              bit has_lane_above_threshold,
                                              bit is_above_threshold_together,
                                              bit has_errors);
    option.per_instance = 1;
    option.comment = "D2C-10, D2C-11, CMP-01 to CMP-07";
    counts_together: coverpoint is_aggregate;
    failed_lane: coverpoint has_failed_lane;
    errors: coverpoint {has_errors, has_lane_above_threshold, is_above_threshold_together} {
      bins no_error = {3'b000};
      bins allowed = {3'b100};
      bins only_sum_above_threshold = {3'b101};
      bins one_lane_above_threshold = {3'b111};
    }
    mode_and_errors: cross counts_together, errors, failed_lane;
  endgroup

  covergroup requests with function sample(bit is_aggregate, bit is_sweep,
                                           bit has_failed_lane,
                                           bit has_errors, bit has_shared_ui);
    option.per_instance = 1;
    option.comment = "D2C-10, either comparison in either test of the remote";
    mode: coverpoint is_aggregate;
    kind: coverpoint is_sweep;
    lanes: coverpoint {has_failed_lane, has_errors, has_shared_ui} {
      bins all_good = {3'b000};
      bins failed_lane = {[3'b100:3'b111]};
      bins single_errors = {3'b010};
      bins shared_ui = {3'b011};
    }
    all: cross mode, kind, lanes;
  endgroup

  // Detection requires consecutive iterations for each Lane, regardless of
  // the remote's settings
  covergroup detections with function sample(bit is_aggregate, bit is_passed);
    option.per_instance = 1;
    option.comment = "MBI-RMB-03, each Lane separately";
    mode: coverpoint is_aggregate;
    passed: coverpoint is_passed;
    all: cross mode, passed;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    comparisons = new();
    requests = new();
    detections = new();
  endfunction

  virtual function void write(sideband_packet t);
    lane_set_t lanes = lanes_of(status.transmit_map) &
                       lanes_of(status.remote_receive_map) & ~masked_lanes;
    lane_levels_s failed_levels = wires.spoiled_at(status.rate);
    int unsigned threshold;
    if (t.direction != SidebandDirectionToRemote || tests.settings == null ||
        t.message != SidebandMsgTxInitDToCResultsResp ||
        tests.settings.kind == PatternKindValid) return;
    if (status.state == StateMbInitRepairMb) begin
      detections.sample(tests.settings.is_aggregate,
                        (~t.data[DATA_LANES-1:0] & lanes) == 0);
      return;
    end
    threshold = 32'(tests.settings.error_threshold);
    comparisons.sample(tests.settings.is_aggregate, (failed_levels.data & lanes) != 0,
                       (counted.failed_lanes(threshold) & lanes) != 0,
                       counted.wrong_ui(lanes) > threshold,
                       counted.wrong_ui(lanes) > 0);
    requests.sample(tests.settings.is_aggregate, tests.is_sweep,
                    (failed_levels.data & lanes) != 0, counted.wrong_ui(lanes) > 0,
                    counted.has_shared_ui());
  endfunction
endclass
