// Results that the selected tuner receives for each test. A test of the local
// Receiver has to match the errors on the wires, and a test of the local
// Transmitter has to match the remote's report. The tuner is either the
// hardware tuner or software, which reads the register with the oldest result
class tuner_result_checker extends uvm_subscriber #(sideband_packet);
  remote_link_status status;
  test_result_checker wires;

  int unsigned results_checked;
  int unsigned failures_checked;

  // Sweeps with every Lane good, by their aggregate result
  int unsigned sums_passed;
  int unsigned sums_failed;

  // Results of a test that software aborted. These are never delivered
  int unsigned results_dropped;

  localparam int unsigned VALID_SLOT = DATA_LANES;
  localparam int unsigned SLOTS = DATA_LANES + 4;
  localparam int unsigned VALID_PASS_BIT = 5;
  localparam int unsigned SUM_PASS_BIT = 4;
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // Side whose pattern is tested. The last value is a sweep that the remote
  // runs
  typedef enum int {TunerTestLocalReceiver, TunerTestLocalTransmitter,
      TunerTestRemoteSweep} tuner_test_e;

  typedef struct {
    tuner_test_e     test;
    lane_set_t lanes_in_use;
    lane_set_t passing_lanes;
    bit        valid_passes;

    // Remote's aggregate result, which is relevant if the remote uses the
    // aggregate comparison. Each Lane may pass while the aggregate fails
    bit        is_aggregate;
    bit        sum_passes;

    // Remote's clock sweep ends with edges, which have a separate register,
    // and has no per-Lane result
    bit        has_verdict;
    bit        may_be_dropped;
  } result_s;

  local result_s expected[$];

  // Abort applies to the whole step. The start of an aborted test may still
  // be sent after it, but no new one is requested until the next step
  local bit is_aborted;
  local logic [4:0] aborted_step;

  // Remote's sweep counts the errors of all Lanes together
  local bit is_sweep_aggregate;
  localparam int unsigned AGGREGATE_BIT = 59;
  local virtual control_if control_vif;

  int unsigned local_edges_judged;

  // Edges of the selected tuner with their arrival times. A message reports
  // the values at the time of its generation. That is at most a few cycles
  // before its first bit, or as long as other packets occupied the wire
  typedef struct {
    realtime   came_at;
    bit [15:0] edges;
  } edge_write_s;
  local edge_write_s edge_writes[$];
  localparam realtime TIME_TO_FORM = 8 * logical_phy_config::CLOCK_PERIOD;

  // Gap longer than the one between two consecutive packets shows an idle
  // wire. The gap is measured from the middle of the last bit, where a packet
  // is reported, to the start of the next one. So 32.5 UI mean consecutive
  // packets, and one cycle later is 33.5
  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam realtime IDLE_GAP = 33 * SIDEBAND_UI;
  local realtime gap_before_burst;
  local realtime busy_since;
  local realtime last_packet_end = -1s;
  localparam int unsigned WRITES_KEPT = 16;
  int unsigned older_edges_taken;

  // Delay of the design's sideband that an injected message fault adds
  local realtime sideband_delay;

  `uvm_component_utils(tuner_result_checker)

  covergroup results with function sample(bit is_software, tuner_test_e test,
                                          bit is_aggregate, bit all_lanes_pass,
                                          bit passes);
    option.per_instance = 1;
    option.comment = "TRAIN-17, what the tuner reads of a test";
    reader: coverpoint is_software;
    kind: coverpoint test;
    counts_together: coverpoint is_aggregate iff (test == TunerTestRemoteSweep);
    verdict: coverpoint passes;
    all: cross reader, kind, verdict;

    // The two cases that an aggregate result distinguishes from the Lanes
    lanes: coverpoint all_lanes_pass iff (test == TunerTestRemoteSweep && is_aggregate);
    sums: cross reader, lanes, verdict {
      ignore_bins sum_is_never_less = binsof(lanes) intersect {0} &&
                                      binsof(verdict) intersect {1};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    results = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionToRemote) begin
      gap_before_burst = t.start_time - last_packet_end;
      if (gap_before_burst > IDLE_GAP) busy_since = t.start_time;
      last_packet_end = $realtime;
      if (t.message == SidebandMsgRxInitDToCSweepDoneWithResults)
        judge_local_edges(t);
      if (t.message inside {SidebandMsgStartTxInitDToCPointTestReq,
                            SidebandMsgStartTxInitDToCEyeSweepReq,
                            SidebandMsgStartRxInitDToCPointTestReq,
                            SidebandMsgStartRxInitDToCEyeSweepReq})
        forget_dropped();
      return;
    end
    if (!(status.state inside {[StateMbTrainValVref:StateMbTrainDataTrainCenter2]}))
      return;
    case (t.message)
      SidebandMsgStartRxInitDToCEyeSweepReq:
        is_sweep_aggregate = t.data[AGGREGATE_BIT];
      SidebandMsgRxInitDToCTxCountDoneReq:
        await_result(TunerTestLocalReceiver, wires.lanes_in_use(),
                     wires.passing_lanes(), wires.valid_passes());
      SidebandMsgRxInitDToCSweepDoneWithResults: await_edges();
      SidebandMsgTxInitDToCResultsResp: await_report(TunerTestLocalTransmitter, t);
      SidebandMsgRxInitDToCResultsResp: await_report(TunerTestRemoteSweep, t);
      default: ;
    endcase
  endfunction

  // Remote reads the values of the active tuner from it
  local function void judge_local_edges(sideband_packet t);
    realtime first_bit = t.start_time - sideband_delay;
    int newest = edge_writes.size() - 1;
    judging_log::note(get_name());
    local_edges_judged++;
    while (newest > 0 && edge_writes[newest].came_at > first_bit) newest--;
    if (newest < 0) return;
    if (t.data == 64'(edge_writes[newest].edges)) return;
    for (int i = newest; i > 0; i--) begin
      if (edge_writes[i].came_at < busy_since - sideband_delay - TIME_TO_FORM)
        break;
      if (t.data != 64'(edge_writes[i-1].edges)) continue;
      older_edges_taken++;
      return;
    end
    `uvm_error("local_edges_reported", $sformatf(
        "expected %016h, written at %0t, actual %s, %0.1f UI after another",
        64'(edge_writes[newest].edges), edge_writes[newest].came_at,
        t.convert2string(), gap_before_burst / SIDEBAND_UI))
  endfunction

  local task follow_edges();
    forever begin
      bit [15:0] edges;
      @(control_vif.cb);
      edges = control_vif.cb.software_is_active === 1 ?
          {control_vif.cb.software_right_edge, control_vif.cb.software_left_edge} :
          {control_vif.cb.tuner_right_edge, control_vif.cb.tuner_left_edge};
      if (edge_writes.size() > 0 && edges == edge_writes[$].edges) continue;
      edge_writes.push_back('{$realtime, edges});
      if (edge_writes.size() > WRITES_KEPT) void'(edge_writes.pop_front());
    end
  endtask

  local function void await_report(tuner_test_e test, sideband_packet t);
    await_result(test, lanes_of(status.receive_map) &
                       lanes_of(status.remote_transmit_map),
                 t.data[DATA_LANES-1:0], t.message_info[VALID_PASS_BIT],
                 t.message_info[SUM_PASS_BIT]);
  endfunction

  // While Valid is trained, only Valid toggles
  local function void await_result(tuner_test_e test, lane_set_t in_use,
                                   lane_set_t passing, bit valid_passes,
                                   bit sum_passes = 1);
    result_s result;
    result.test = test;
    result.lanes_in_use = wires.trains_valid() ? '0 : in_use;
    result.passing_lanes = passing & result.lanes_in_use;
    result.valid_passes = valid_passes;
    result.sum_passes = sum_passes;
    result.has_verdict = !wires.spoiler.disturbs_training;
    result.is_aggregate = test == TunerTestRemoteSweep && is_sweep_aggregate;
    result.may_be_dropped = is_aborted && test != TunerTestRemoteSweep ||
                            wires.spoiler.disturbs_training;
    expected.push_back(result);
  endfunction

  local function void await_edges();
    result_s result;
    result.test = TunerTestLocalReceiver;
    result.may_be_dropped = is_aborted || wires.spoiler.disturbs_training;
    expected.push_back(result);
  endfunction

  virtual task run_phase(uvm_phase phase);

    // Build with injected faults sets it after time 0
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         sideband_delay))
      sideband_delay = 0;
    fork
      follow_edges();
    join_none
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.reset !== 0) begin
        expected.delete();
        is_aborted = 0;
        continue;
      end
      if (control_vif.cb.training_step !== aborted_step) is_aborted = 0;
      if (control_vif.cb.software_abort === 1) note_abort();
      if (control_vif.cb.link_state === SBINIT_CODE) forget_dropped();
      if (control_vif.cb.link_state inside {RESET_CODE, TRAINERROR_CODE})
        note_failure();
      if (control_vif.cb.tuner_is_active === 1 &&
          control_vif.cb.tuner_result_valid === 1)
        judge(0, control_vif.cb.tuner_result_is_remote,
              control_vif.cb.tuner_result_lanes, control_vif.cb.tuner_result_passes);
      if (control_vif.cb.software_takes_result === 1 &&
          control_vif.cb.software_result_valid === 1)
        judge(1, control_vif.cb.software_result_is_remote,
              control_vif.cb.software_result_lanes,
              control_vif.cb.software_result_passes);
    end
  endtask

  // Current test may be complete on the wire and still pending in the
  // design
  local function void note_abort();
    is_aborted = 1;
    aborted_step = control_vif.cb.training_step;
    foreach (expected[i])
      if (expected[i].test != TunerTestRemoteSweep) expected[i].may_be_dropped = 1;
  endfunction

  // At the next test or training such a result has arrived or will never
  // arrive. If it stayed in the list, it would be taken for the next valid one
  local function void forget_dropped();
    if (control_vif.software_result_valid !== 0) return;
    while (expected.size() > 0 && expected[0].may_be_dropped) begin
      void'(expected.pop_front());
      results_dropped++;
    end
  endfunction

  // Failing training may end before the design has the result ready
  local function void note_failure();
    foreach (expected[i]) expected[i].may_be_dropped = 1;
  endfunction

  local function void judge(bit is_software, logic is_remote,
                            logic [SLOTS-1:0] slots, logic passes);
    result_s wanted;
    bit all_pass;
    while (expected.size() > 0 && expected[0].may_be_dropped &&
           !fits(expected[0], is_remote, slots, passes)) begin
      void'(expected.pop_front());
      results_dropped++;
    end
    if (expected.size() == 0 && wires.spoiler.disturbs_training) return;
    if (expected.size() == 0) begin
      `uvm_error("result_has_test", $sformatf(
          "expected none, actual Lanes %05h and 0b%b", slots, passes))
      return;
    end
    wanted = expected.pop_front();
    judging_log::note(get_name());
    results_checked++;
    all_pass = is_good(wanted);
    if (wanted.has_verdict) begin
      failures_checked += 32'(!all_pass);
      results.sample(is_software, wanted.test, wanted.is_aggregate,
                     wanted.passing_lanes == wanted.lanes_in_use, all_pass);
      if (wanted.is_aggregate && wanted.valid_passes &&
          wanted.passing_lanes == wanted.lanes_in_use)
        if (wanted.sum_passes) sums_passed++;
        else sums_failed++;
    end
    if (!fits(wanted, is_remote, slots, passes))
      `uvm_error("tuner_sees_result", $sformatf(
          {"in %s expected of %s%s the good Lanes %04h of %04h, Valid %0d ",
           "and all %0d, actual Lanes %05h, all 0b%b, of the remote 0b%b"},
          status.state.name(), wanted.test.name(),
          wanted.is_aggregate ? " together" : "", wanted.passing_lanes,
          wanted.lanes_in_use, wanted.valid_passes, all_pass, slots, passes,
          is_remote))
  endfunction

  local function bit is_good(result_s wanted);
    if (wanted.is_aggregate) return wanted.sum_passes && wanted.valid_passes;
    return wanted.passing_lanes == wanted.lanes_in_use && wanted.valid_passes;
  endfunction

  local function bit fits(result_s wanted, logic is_remote,
                          logic [SLOTS-1:0] slots, logic passes);
    if (is_remote !== (wanted.test == TunerTestRemoteSweep)) return 0;
    if (!wanted.has_verdict) return 1;
    return (slots[DATA_LANES-1:0] & wanted.lanes_in_use) ===
               wanted.passing_lanes &&
           slots[VALID_SLOT] === wanted.valid_passes &&
           passes === is_good(wanted);
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    foreach (expected[i])
      if (!expected[i].may_be_dropped)
        `uvm_error("result_arrives", $sformatf(
            "expected a result of %s, actual none", expected[i].test.name()))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("tuner_results_summary", $sformatf(
        {"%0d checked, %0d of them failures, %0d dropped after an abort, ",
         "with good Lanes %0d sums passed and %0d failed, own edges reported %0d ",
         "times, %0d of them older ones that had to wait"},
        results_checked, failures_checked, results_dropped, sums_passed,
        sums_failed, local_edges_judged, older_edges_taken), UVM_LOW)
  endfunction
endclass
