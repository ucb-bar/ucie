// Link status on RDI has to match the result of the training, and RDI has
// to report a training while it runs. The Adapter uses speed and width in each
// cycle of Active and Retrain. In Active neither changes. In a Retrain the
// speed changes only with SPEEDIDLE and the width only once REPAIR is complete
class link_report_checker extends uvm_subscriber #(layer_event);
  uvm_analysis_imp_state #(training_state_e, link_report_checker) state_imp;
  uvm_analysis_imp_packet #(sideband_packet, link_report_checker) packet_imp;

  remote_link_status status;

  // From the last message of SPEEDIDLE or REPAIR to the pins
  localparam realtime LATEST_CHANGE = 500ns;

  // Spec defines no time for the end of the report once the link is in
  // Active
  localparam realtime LONGEST_REPORT = 100ns;

  // Pattern after a longer silence than this starts a new training
  localparam realtime LONGEST_PATTERN_GAP = 500ns;

  // Either side requested the end, or the design timed out. The remainder of a
  // pattern may still be sent after that
  local bit is_ending;
  local bit is_in_linkerror;

  local realtime last_pattern;
  local bit is_reported;
  local bit is_in_reset;
  local bit is_link_up;
  int unsigned reports_judged;
  int unsigned clocks_judged;

  // Expected values of the pins, and whether the step that may change them is
  // active
  local data_rate_e rate_now;
  local bit [2:0] width_now;
  local bit is_rate_open;
  local bit is_width_undecided;
  local realtime rate_step_over;
  local realtime width_step_over;

  // Responses of the step so far, one from each die. A die leaves the step
  // once it has sent and received one
  local bit [1:0] rate_answers;
  local bit [1:0] width_answers;
  local bit has_wrong_rate;
  local bit has_wrong_width;
  local virtual rdi_if rdi_vif;

  // Failure in SBINIT has no message, and RDI doesn't report a failure that
  // the design may still retry
  localparam logic [3:0] TRAINERROR_CODE = 7;
  local virtual control_if control_vif;

  localparam bit [2:0] WIDTH_X4 = 3'b000;
  localparam bit [2:0] WIDTH_X8 = 3'b001;
  localparam bit [2:0] WIDTH_X16 = 3'b010;

  `uvm_component_utils(link_report_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    state_imp = new("state_imp", this);
    packet_imp = new("packet_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  // Remote enters one of these states only together with the design. That
  // is no longer certain once either of them requested the end, or once the
  // design timed out while its last response was in transmission
  virtual function void write_state(training_state_e t);
    if (control_vif.link_state === TRAINERROR_CODE) is_ending = 1;
    if (t inside {[StateMbInitParam:StateMbTrainRepair]}) judge_training(t.name());
  endfunction

  virtual function void write_packet(sideband_packet t);
    if (!t.is_clock_pattern) note_step(t);
    if (t.message == SidebandMsgTrainErrorEntryReq && !t.is_clock_pattern) is_ending = 1;
    if (!t.is_clock_pattern || t.direction != SidebandDirectionToRemote) return;

    // In LinkError only the remainder of an earlier training can arrive
    if ($realtime - last_pattern > LONGEST_PATTERN_GAP && !is_in_linkerror)
      is_ending = 0;
    if (control_vif.link_state === TRAINERROR_CODE) is_ending = 1;
    last_pattern = $realtime;
    judge_training("SBINIT");
  endfunction

  local function void judge_training(string state);
    if (is_ending || is_in_reset) return;
    judging_log::note(get_name());
    reports_judged++;
    if (!is_reported)
      `uvm_error("training_reported", $sformatf(
          "expected pl_phyinrecenter 1 in %s, actual 0", state))
  endfunction

  // Either side may be the first to continue
  local function void note_step(sideband_packet t);
    case (t.message)
      SidebandMsgPhyRetrainRetrainStartResp,
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeResp: begin
        is_rate_open = 1;
        rate_step_over = 0;
      end
      SidebandMsgMbTrainSpeedIdleDoneResp: begin
        rate_answers[t.direction == SidebandDirectionToRemote] = 1;
        if (&rate_answers) rate_step_over = $realtime;
      end
      SidebandMsgMbTrainTxSelfCalDoneReq: if (rate_step_over == 0) is_rate_open = 0;
      SidebandMsgMbTrainRepairEndReq: begin
        is_width_undecided = 1;
        width_step_over = 0;
      end
      SidebandMsgMbTrainRepairEndResp: begin
        width_answers[t.direction == SidebandDirectionToRemote] = 1;
        if (&width_answers) width_step_over = $realtime;
      end
      default: ;
    endcase
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      watch_pins();
      watch_report();
    join
  endtask

  local task watch_pins();
    bit was_active;
    forever begin
      layer_pins_s now;
      bit is_in_active;
      @(rdi_vif.monitor_cb);
      now = rdi_vif.monitor_cb.pins;
      is_in_active = rdi_vif.monitor_cb.reset === 0 && is_active(now.pl_state_sts);
      if (is_in_active && !was_active) start_link();
      was_active = is_in_active;
      settle_steps();
      if (is_in_active || rdi_vif.monitor_cb.reset === 0 &&
                          now.pl_state_sts === StatusRetrain)
        judge_pins(now.pl_speedmode, now.pl_lnk_cfg);
      else begin
        has_wrong_rate = 0;
        has_wrong_width = 0;
      end
    end
  endtask

  local function void start_link();
    rate_now = status.trained.rate;
    width_now = expected_width();
    is_rate_open = 0;
    is_width_undecided = 0;
    rate_answers = '0;
    width_answers = '0;
  endfunction

  // The later of the two responses counts
  local function void settle_steps();
    if (is_rate_open && rate_step_over != 0 &&
        $realtime - rate_step_over > LATEST_CHANGE) begin
      is_rate_open = 0;
      rate_answers = '0;
      rate_now = status.rate;
    end
    if (is_width_undecided && width_step_over != 0 &&
        $realtime - width_step_over > LATEST_CHANGE) begin
      is_width_undecided = 0;
      width_answers = '0;
      width_now = code_of(status.narrower_lanes());
    end
  endfunction

  // Reports once for each time that a pin becomes wrong
  local function void judge_pins(logic [2:0] speed, logic [2:0] width);
    bit is_rate_right = speed === 3'(rate_now) ||
        is_rate_open && rate_now != DataRate4Gt && speed === 3'(rate_now - 1);
    bit is_width_right = width === width_now ||
        is_width_undecided && width === code_of(status.narrower_lanes());
    clocks_judged++;
    if (!is_rate_right && !has_wrong_rate)
      `uvm_error("rdi_speed_holds", $sformatf(
          "expected %s all through Active and Retrain, actual code 0b%b",
          rate_now.name(), speed))
    if (!is_width_right && !has_wrong_width)
      `uvm_error("rdi_width_holds", $sformatf(
          "expected 0b%b all through Active and Retrain, actual 0b%b", width_now,
          width))
    has_wrong_rate = !is_rate_right;
    has_wrong_width = !is_width_right;
  endfunction

  local task watch_report();
    forever begin
      wait (is_link_up);
      #(LONGEST_REPORT);
      if (is_link_up && is_reported)
        `uvm_error("training_report_ends",
                   "expected pl_phyinrecenter 0 in Active, actual 1")
      else begin
        wait (!is_link_up || is_reported);
        if (is_link_up)
          `uvm_error("training_report_ends",
                     "expected pl_phyinrecenter 0 while Active lasts, actual 1")
      end
      wait (!is_link_up);
    end
  endtask

  local function void note(layer_event t);
    if (t.kind == LayerEventResetStarted) is_in_reset = 1;
    if (t.kind == LayerEventResetEnded) is_in_reset = 0;

    // From then on the design trains again once it sends its pattern,
    // regardless of the state of a remote that hasn't detected this
    if (t.kind == LayerEventResetEnded) is_ending = 1;
    is_in_linkerror = t.now.pl_state_sts == StatusLinkError;
    if (is_in_linkerror || t.now.pl_trainerror === 1) is_ending = 1;
    is_reported = t.now.pl_phyinrecenter === 1;
    is_link_up = !is_in_reset && is_active(t.now.pl_state_sts);
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("link_status_reports", $sformatf(
        "%0d states seen reported as training, %0d clocks of speed and width",
        reports_judged, clocks_judged), UVM_LOW)
  endfunction

  // Both pins are valid from the entry into Active, and the result of the
  // training is known at that time
  virtual function void write(layer_event t);
    remote_link_status link = status.trained;
    note(t);
    if (t.kind != LayerEventStatusChanged || !is_active(t.now.pl_state_sts) ||
        is_active(t.past.pl_state_sts)) return;
    if (t.now.pl_speedmode !== 3'(link.rate))
      `uvm_error("rdi_speed_is_link_speed",
                 $sformatf("expected %0d, actual %0d", link.rate,
                           t.now.pl_speedmode))
    if (t.past.pl_state_sts == StatusReset &&
        t.now.pl_max_speedmode !== (link.negotiated_rate > DataRate32Gt))
      `uvm_error("rdi_maximum_is_agreed", $sformatf(
          "expected pl_max_speedmode as agreed on %s, actual %0d",
          link.negotiated_rate.name(), t.now.pl_max_speedmode))
    if (t.now.pl_lnk_cfg !== expected_width())
      `uvm_error("rdi_width_is_link_width",
                 $sformatf("expected %0d, actual %0d", expected_width(),
                           t.now.pl_lnk_cfg))
  endfunction

  local function bit [2:0] expected_width();
    return code_of(status.trained.narrower_lanes());
  endfunction

  local function bit [2:0] code_of(int unsigned lanes);
    case (lanes)
      DATA_LANES: return WIDTH_X16;
      HALF_LANES: return WIDTH_X8;
      default:    return WIDTH_X4;
    endcase
  endfunction
endclass
