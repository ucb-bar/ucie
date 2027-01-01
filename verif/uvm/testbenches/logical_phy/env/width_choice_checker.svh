// Checks the initiator of a link width. Software reads "UCIe autonomously
// changed the Link width or speed to correct Link reliability related issues".
// A REPAIR from LINKSPEED results from failed Lanes. A REPAIR directly from
// PHYRETRAIN was requested by the software of either die, unless the local test
// in LINKSPEED before it failed a Lane in use. That change corrects a fault
// found by the hardware, even if the local software also named a Lane. A link
// that comes up with a reduced width is also the choice of the hardware, unless
// software selected a target width. The Lanes that both directions use
// determine a change, because one direction may only follow the other.
//
// Training that starts has no width of its own yet. "Module width Degrade" in
// the error log of a training that ends in SBINIT can only remain from the
// previous link, so each cycle there shows the full width without an initiator.
// Only the degrade is a rule of the spec. The Adapter doesn't use `pl_lnk_cfg`
// outside of Active and Retrain, so the rules for the width and the initiator
// belong to this testbench and show that no state of the old link remains
class width_choice_checker extends uvm_subscriber #(layer_event);
  uvm_analysis_imp_packet #(sideband_packet, width_choice_checker) packet_imp;
  uvm_analysis_imp_state #(training_state_e, width_choice_checker) state_imp;

  remote_link_status status;
  lane_code_checker lane_codes;

  // Maximum width that software requests
  lane_map_e target_width = LaneMapAll;

  int unsigned chosen_by_software;
  int unsigned chosen_by_hardware;

  int unsigned starts_judged;

  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] TRAINERROR_CODE = 7;
  localparam bit [2:0] WIDTH_X8 = 3'b001;
  localparam bit [2:0] WIDTH_X16 = 3'b010;

  local bit repairs_by_request;
  local bit is_requested_now;
  local bit has_changed;
  local bit is_first_link;
  local lane_set_t lanes_before;
  local training_state_e last;
  local virtual control_if control_vif;

  typedef enum int {
    WidthCauseRequested,
    WidthCauseLinkSpeedTest,
    WidthCauseTestBeforeRetrain,
    WidthCauseNamedLaneAndTestFailed,
    WidthCauseTestAndLaneNamed
  } cause_e;

  `uvm_component_utils(width_choice_checker)

  covergroup choices with function sample(cause_e cause);
    option.per_instance = 1;
    option.comment = "why a REPAIR changed the width";

    // Last cause is only possible with a named Lane that an x8 module
    // doesn't have. Any other named Lane outside of the bad half leaves no
    // width.
    width_changed: coverpoint cause;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    choices = new();
    packet_imp = new("packet_imp", this);
    state_imp = new("state_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.message == SidebandMsgPhyRetrainRetrainStartResp)
      repairs_by_request = t.message_info[2:0] == RetrainEncodingRepair;
    if (t.message == SidebandMsgMbTrainLinkSpeedExitToRepairReq) repairs_by_request = 0;
  endfunction

  virtual function void write_state(training_state_e t);
    if (t == StateReset) begin
      is_requested_now = 0;
      has_changed = 0;
      is_first_link = 1;
    end
    if (t == StateMbTrainRepair) lanes_before = lanes_in_use();
    if (last == StateMbTrainRepair && lanes_in_use() != lanes_before) begin
      is_requested_now = repairs_by_request && !lane_codes.has_failed_lanes;
      has_changed = 1;
      choices.sample(cause_of_change());
    end
    last = t;
  endfunction

  local function cause_e cause_of_change();
    if (!repairs_by_request) return WidthCauseLinkSpeedTest;
    if (!lane_codes.has_failed_lanes) return WidthCauseRequested;
    if (!lane_codes.has_named_lane) return WidthCauseTestBeforeRetrain;
    return lane_codes.is_narrowed_by_test ?
           WidthCauseTestAndLaneNamed :
           WidthCauseNamedLaneAndTestFailed;
  endfunction

  local function lane_set_t lanes_in_use();
    return lanes_of(status.transmit_map) & lanes_of(status.receive_map);
  endfunction

  virtual function void write(layer_event t);
    if (t.kind == LayerEventResetStarted) has_changed = 0;
    if (t.kind != LayerEventStatusChanged || !is_active(t.now.pl_state_sts) ||
        is_active(t.past.pl_state_sts)) return;
    judging_log::note(get_name());
    if (is_first_link && target_width == LaneMapAll &&
        lanes_in_use() != lanes_of(status.full_width())) has_changed = 1;
    if (has_changed) judge();
    has_changed = 0;
    is_first_link = 0;
  endfunction

  // Runs until the cycle in which the error log captures the values
  virtual task run_phase(uvm_phase phase);
    bit was_in_sbinit;
    bit has_failed;
    forever begin
      bit is_starting;
      @(control_vif.cb);
      is_starting = control_vif.cb.reset === 0 &&
          (control_vif.cb.link_state === SBINIT_CODE ||
           was_in_sbinit && control_vif.cb.link_state === TRAINERROR_CODE);
      if (is_starting && !was_in_sbinit) starts_judged++;
      if (!is_starting) has_failed = 0;
      else if (!has_failed) judge_start(has_failed);
      was_in_sbinit = control_vif.cb.link_state === SBINIT_CODE;
    end
  endtask

  // Software may select a width that the link starts with. An x8 module may
  // show eight Lanes or all sixteen, as the spec gives no value before the dies
  // agree
  local function void judge_start(output bit has_failed);
    bit [2:0] full = status.full_width() == LaneMapAll ? WIDTH_X16 : WIDTH_X8;
    has_failed = control_vif.cb.is_degraded !== 0 ||
                 control_vif.cb.is_width_requested !== 0 ||
                 target_width == LaneMapAll &&
                 !(control_vif.cb.link_width inside {full, WIDTH_X16});
    if (has_failed)
      `uvm_error("first_width_reported", $sformatf(
          "expected 0b%b, no degrade and no choice, actual 0b%b, 0b%b, 0b%b", full,
          control_vif.cb.link_width, control_vif.cb.is_degraded,
          control_vif.cb.is_width_requested))
  endfunction

  local function void judge();
    if (is_requested_now) chosen_by_software++;
    else chosen_by_hardware++;
    if (control_vif.is_width_requested !== is_requested_now)
      `uvm_error("width_choice", $sformatf(
          "expected a width that %s chose, actual 0b%b",
          is_requested_now ? "software" : "the hardware", control_vif.is_width_requested))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("width_choices_summary", $sformatf(
        "software %0d, the hardware %0d, trainings that began %0d",
        chosen_by_software, chosen_by_hardware, starts_judged), UVM_LOW)
  endfunction
endclass
