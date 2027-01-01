`uvm_analysis_imp_decl(_repair)

// Each pattern of the design arrives correct and complete, on each Lane without
// channel errors, and without any additional UI. The remote compares the
// pattern with the tables of the spec
class transmit_pattern_checker extends uvm_subscriber #(pattern_judge);
  uvm_analysis_imp_repair #(repair_pattern_detector,
                            transmit_pattern_checker) repair_imp;

  remote_link_status status;
  channel_faults wires;

  // Intentionally broken message may end a pattern early
  message_spoiler spoiler;

  // Lanes that the local software requested to be stuck
  lane_set_t injected_lanes;

  int unsigned patterns_checked;

  `uvm_component_utils(transmit_pattern_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    repair_imp = new("repair_imp", this);
  endfunction

  // Remote determines the UI of a pattern from Valid, so without it no Lane
  // can be correct
  virtual function void write(pattern_judge t);
    bit [pattern_judge::JUDGED_LANES-1:0] wrong =
        t.wrong_lanes(wires.counted.valid_errors());
    lane_levels_s spoiled = wires.spoiled_at(status.rate);
    if (spoiler.disturbs_training || spoiled.clock_p ||
        spoiled.clock_n || spoiled.valid) return;
    wrong[DATA_LANES-1:0] &= lanes_of(status.receive_map) & ~spoiled.data &
                              ~injected_lanes;

    // This state exists to detect Lanes in the wrong order
    if (t.pattern_kind() == PatternKindValid ||
        status.state == StateMbInitReversalMb && wires.is_reversed)
      wrong[DATA_LANES-1:0] = '0;
    judging_log::note(get_name());
    patterns_checked++;
    if (wrong != 0)
      `uvm_error("pattern_as_specified", $sformatf(
          "in %s expected no wrong Lane, actual %05h, %s", status.state.name(),
          wrong, t.convert2string()))
  endfunction

  // All iterations are consecutive, on each clock Lane and on Track
  virtual function void write_repair(repair_pattern_detector t);
    lane_levels_s spoiled = wires.spoiled_at(status.rate);
    if (spoiler.disturbs_training || spoiled.clock_p ||
        spoiled.clock_n || spoiled.track) return;
    judging_log::note(get_name());
    patterns_checked++;
    if (t.longest_run != training_pattern::REPAIR_ITERATIONS)
      `uvm_error("pattern_as_specified", $sformatf(
          "expected %0d iterations of clock repair on %s, actual %0d in a row",
          training_pattern::REPAIR_ITERATIONS, t.lane, t.longest_run))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("patterns_summary", $sformatf("%0d checked", patterns_checked), UVM_LOW)
  endfunction
endclass
