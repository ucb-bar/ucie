`uvm_analysis_imp_decl(_judged)

// Design leaves REVERSALMB only with a Lane order that a test has
// confirmed. The remote first clears its errors, then receives the pattern, and
// more than half of its Lanes detect it. After the design reversed the Lanes
// the complete test repeats
class reversal_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_judged #(pattern_judge, reversal_checker) judged_imp;

  remote_link_status status;
  message_spoiler spoiler;

  int unsigned tests_judged;

  // State of the current test, and the result of the last one
  local bit is_cleared;
  local bit has_pattern;
  local bit is_whole;
  local bit has_majority;

  `uvm_component_utils(reversal_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    judged_imp = new("judged_imp", this);
  endfunction

  virtual function void write_judged(pattern_judge t);
    if (status.state == StateMbInitReversalMb) has_pattern = 1;
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern || spoiler.disturbs_training) return;
    case (t.message)
      SidebandMsgMbInitReversalMbInitReq:
        if (t.direction == SidebandDirectionToRemote) start_test();
      SidebandMsgMbInitReversalMbClearErrorResp:
        if (t.direction == SidebandDirectionFromRemote) begin
          start_test();
          is_cleared = 1;
        end
      SidebandMsgMbInitReversalMbResultResp:
        if (t.direction == SidebandDirectionFromRemote) note_result(t);
      SidebandMsgMbInitReversalMbDoneReq:
        if (t.direction == SidebandDirectionToRemote) judge();
      default: ;
    endcase
  endfunction

  local function void start_test();
    is_cleared = 0;
    has_pattern = 0;
    is_whole = 0;
    has_majority = 0;
  endfunction

  // Half of the Lanes isn't a majority
  local function void note_result(sideband_packet t);
    lane_set_t passing = t.data[DATA_LANES-1:0] &
                         lanes_of(status.full_width());
    is_whole = is_cleared && has_pattern;
    has_majority = 2 * $countones(passing) > status.module_lanes();
    is_cleared = 0;
    has_pattern = 0;
  endfunction

  local function void judge();
    judging_log::note(get_name());
    tests_judged++;
    if (!is_whole || !has_majority)
      `uvm_error("reversal_is_tested", $sformatf(
          "expected a test with a majority of good Lanes first, actual %s",
          !is_whole ? "none that is whole" : "no majority"))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("reversal_tests", $sformatf("%0d checked", tests_judged), UVM_LOW)
  endfunction
endclass
