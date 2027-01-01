// Remote detected no signal on a clock Lane, Track or Valid of the design.
// This package has no repair for these Lanes, so the design has to request the
// end of the training next. Any other request would continue the training
class failed_result_checker extends uvm_subscriber #(sideband_packet);
  localparam bit [2:0] CLOCK_LANES = 3'b111;
  localparam int unsigned VALID_BIT = 0;

  // Time from the last bit of the result to the first bit of the design's
  // request. The spec defines no value, and this one is short compared with the
  // 8 ms of a state
  localparam realtime LONGEST_REACTION = 1us;

  message_spoiler spoiler;

  int unsigned failures_judged;

  local virtual control_if control_vif;
  local sideband_msg_e failed_result;
  local bit is_open;
  local realtime failed_at;

  `uvm_component_utils(failed_result_checker)

  covergroup failures with function sample(bit is_valid, bit [2:0] clock_lanes);
    option.per_instance = 1;
    option.comment = "REPAIRCLK and REPAIRVAL, patterns of the design that the remote missed";
    lanes: coverpoint {is_valid, clock_lanes} {
      wildcard bins valid = {4'b1???};
      bins clock_p = {4'b0110};
      bins clock_n = {4'b0101};
      bins track = {4'b0011};
      bins several = {4'b0000, 4'b0001, 4'b0010, 4'b0100};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    failures = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(posedge control_vif.reset);
      is_open = 0;
    end
  endtask

  // Software may skip the check of the clock Lanes
  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) is_open = 0;
    else if (t.direction == SidebandDirectionToRemote) follow_local_request(t);
    else if (t.message inside {SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp})
      is_open = 0;
    else if (spoiler.disturbs_training) return;
    else if (t.message == SidebandMsgMbInitRepairClkResultResp &&
             t.message_info[2:0] != CLOCK_LANES && !control_vif.skips_clock_check)
      open(t);
    else if (t.message == SidebandMsgMbInitRepairValResultResp &&
             !t.message_info[VALID_BIT]) open(t);
  endfunction

  local function void open(sideband_packet t);
    is_open = 1;
    failed_result = t.message;
    failed_at = $realtime;
    failures_judged++;
    judging_log::note(get_name());
    failures.sample(t.message == SidebandMsgMbInitRepairValResultResp,
                    t.message_info[2:0]);
  endfunction

  // Design may still respond to requests of the remote and report a
  // LinkError
  local function void follow_local_request(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    if (!is_open || t.start_time < failed_at ||
        !messages.is_request(t.message) ||
        messages.is_link_management_request(t.message)) return;
    is_open = 0;
    if (t.message != SidebandMsgTrainErrorEntryReq)
      `uvm_error("failed_result_ends", $sformatf(
          "expected {TRAINERROR Entry req} after a failed %s, actual %s",
          failed_result.name(), t.convert2string()))
    else if (t.start_time - failed_at > LONGEST_REACTION &&
             control_vif.is_paused !== 1)
      `uvm_error("failed_result_ends", $sformatf(
          "expected {TRAINERROR Entry req} within %0t after %s, actual %0t",
          LONGEST_REACTION, failed_result.name(), t.start_time - failed_at))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("failed_results_summary", $sformatf("%0d checked", failures_judged),
              UVM_LOW)
  endfunction
endclass
