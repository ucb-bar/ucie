// `rxDrop` requires the chip to discard received words, as LinkError may
// corrupt them. It has to rise with the cause of a LinkError, regardless of the
// time until RDI enters that state, and to stay high through LinkError, Reset
// and the next training until RDI is in Active again. Without a cause it has to
// be low in Active. The causes visible at the pins are TRAINERROR,
// `lp_linkerror`, a Start by software, the LinkError request of the remote, a
// response timeout and an error in a sideband packet. No pin shows a
// recalibration whose first or last request got no response in time, so that
// cause is derived from the messages
class receive_drop_checker extends uvm_component;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // One clock in the controller and one flop to the pin
  localparam int unsigned CLOCKS_TO_TELL = 2;

  typedef enum int {LinkErrorCauseTrainError, LinkErrorCauseAdapterReq,
      LinkErrorCauseSoftwareStart, LinkErrorCauseRemoteReq,
                 LinkErrorCauseRespTimeout, LinkErrorCausePacketError,
                 LinkErrorCauseRecalibrationTimeout} cause_e;
  int unsigned causes[cause_e];

  int unsigned clocks_due;
  int unsigned clocks_without_cause;
  int unsigned causes_judged;
  int unsigned longest_wait;

  failure_reason_checker failure_reasons;

  local virtual control_if control_vif;
  local virtual rdi_if rdi_vif;

  // From LinkError or a reset until Active
  local bit is_due = 1;
  local int unsigned clocks_active;
  local int unsigned clocks_since_cause;
  local int unsigned clocks_since_error = CLOCKS_TO_TELL + 1;

  // Clocks for which the pin has been high in Active without a cause so far
  local int unsigned clocks_unexplained;
  local bit has_complained;

  `uvm_component_utils(receive_drop_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(
            this, "", "control", control_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "an interface of the testbench is missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.reset !== 0) start_over();
      else judge(control_vif.cb.drops_received, rdi_vif.monitor_cb.pins.pl_state_sts,
                 is_cause_there(control_vif.cb.drops_received === 1));
    end
  endtask

  // Formal checks the pin in rdi_controller with an independent list of causes.
  // Not every packet error ends the link, for example a packet that was cut
  // off. So a packet error permits a rise and does not require one. The same
  // applies to the recalibration, as a timeout may take up to 1.5 times its
  // value
  local function bit is_cause_there(bit is_up);
    bit now[cause_e];
    now[LinkErrorCauseTrainError] = control_vif.cb.link_state === TRAINERROR_CODE;
    now[LinkErrorCauseAdapterReq] = rdi_vif.monitor_cb.pins.lp_linkerror === 1;
    now[LinkErrorCauseSoftwareStart] = control_vif.cb.has_new_start === 1;
    now[LinkErrorCauseRemoteReq] = control_vif.cb.remote_requested_linkerror === 1;
    now[LinkErrorCauseRespTimeout] = control_vif.cb.sideband_timeout_event === 1;
    if (control_vif.cb.has_fatal_packet === 1) clocks_since_error = 0;
    else if (clocks_since_error <= CLOCKS_TO_TELL) clocks_since_error++;
    now[LinkErrorCausePacketError] = is_up && clocks_since_error <= CLOCKS_TO_TELL;
    now[LinkErrorCauseRecalibrationTimeout] =
        is_up && failure_reasons.has_recalibration_run_out($realtime);
    is_cause_there = 0;
    foreach (now[cause])
      if (now[cause]) begin
        is_cause_there = 1;
        if (clocks_since_cause == 0 && clocks_active > 0) causes[cause]++;
      end
  endfunction

  local function void start_over();
    is_due = 1;
    clocks_active = 0;
    clocks_since_cause = 0;
    clocks_unexplained = 0;
    has_complained = 0;
  endfunction

  local function void judge(logic is_up, logic [3:0] status, bit has_cause);
    judging_log::note(get_name());
    explain(is_up, has_cause, status === StatusActive);
    if (status === StatusActive) begin
      clocks_active++;
      judge_active(is_up, has_cause);
      return;
    end
    if (clocks_since_cause > longest_wait) longest_wait = clocks_since_cause;
    clocks_active = 0;
    clocks_since_cause = 0;
    if (status === StatusLinkError) is_due = 1;
    if (!is_due) return;
    clocks_due++;
    if (is_up !== 1) complain("1 until Active", is_up);
  endfunction

  // Cause may be visible later than the rise, after RDI has left Active
  local function void explain(logic is_up, bit has_cause, bit is_active);
    if (has_cause || clocks_since_cause > 0) clocks_unexplained = 0;
    else if (clocks_unexplained > 0 ||
             is_active && !is_due && is_up !== 0) begin
      clocks_unexplained++;
      if (clocks_unexplained > CLOCKS_TO_TELL) begin
        complain("0 without a cause of LinkError", 1);
        clocks_unexplained = 0;
      end
    end
  endfunction

  local function void judge_active(logic is_up, bit has_cause);
    if (has_cause || clocks_since_cause > 0) begin
      clocks_since_cause++;
      if (clocks_since_cause == CLOCKS_TO_TELL + 1) causes_judged++;
      if (clocks_since_cause > CLOCKS_TO_TELL && is_up !== 1)
        complain("1 with a cause of LinkError", is_up);
    end else if (clocks_active >= CLOCKS_TO_TELL) begin
      is_due = 0;
      if (is_up === 0 && clocks_unexplained == 0) has_complained = 0;
      clocks_without_cause++;
    end
  endfunction

  local function void complain(string expected, logic is_up);
    if (has_complained) return;
    has_complained = 1;
    `uvm_error("receive_drop_matches_linkerror", $sformatf(
        "expected rxDrop at %s, actual 0b%b with RDI in %s", expected, is_up,
        state_status_e'(rdi_vif.monitor_cb.pins.pl_state_sts)))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("receive_drop_summary", $sformatf(
        {"%0d causes in Active, RDI left at most %0d clocks after one. ",
         "%0d clocks without a cause, %0d from LinkError or a reset to Active"},
        causes_judged, longest_wait, clocks_without_cause, clocks_due), UVM_LOW)
    foreach (causes[cause])
      `uvm_info("receive_drop_causes_summary", $sformatf("%s %0d times", cause.name(),
                                                 causes[cause]), UVM_LOW)
  endfunction
endclass
