// Design stays in RESET for the minimum residency each time that it enters
// RESET. The design is silent in RESET, so at least this time passes between
// the last message of a link and the first pattern of the next one, regardless
// of how the link ended. "Any in-progress sideband packets must finish
// transmission before entering RESET state", so no message of the design ends
// in RESET
class reset_time_checker extends uvm_component;
  uvm_analysis_imp_packet #(sideband_packet, reset_time_checker) packet_imp;
  uvm_analysis_imp_event #(layer_event, reset_time_checker) event_imp;

  realtime residency_minimum;

  int unsigned times_checked;

  // Packets after LinkError that ended in TRAINERROR, and those that ended when
  // RESET started, within the tolerance of the status
  int unsigned ended_in_trainerror;
  int unsigned ended_at_entry;

  // Reset pin is independent of the state machine's transition to RESET, so
  // it may be asserted during the last bit of a message. The reset takes effect
  // at the next rising clock edge. The output cell captures that bit at the
  // same edge and drives it until the clock falls. No other bit may be sent
  // during a reset
  local realtime reset_rose;
  local realtime reset_fell;
  local bit has_taken_reset;
  local realtime reset_taken;
  local bit is_cell_empty;
  local realtime cell_emptied;
  int unsigned ended_in_reset;

  // The monitor reports a packet at its end
  localparam realtime PACKET_TIME = 80ns;

  // Status may change a few cycles after the state
  localparam realtime SLACK = 4 * 1.25ns;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] TRAINERROR_CODE = 7;
  local virtual control_if control_vif;
  local virtual sideband_start_if sideband_start_vif;

  // Last activity of the design that isn't allowed in RESET
  typedef enum int {
    LastActivityNone, LastActivityDomainReset, LastActivityLinkError, LastActivityMessage,
        LastActivityOtherState
  } last_activity_e;
  local last_activity_e reason;

  // RDI has been in LinkError since the design was last in RESET
  local bit had_linkerror;
  local realtime reset_start;
  local realtime reset_entered;

  // Delay of each message of the design in a build with injected faults
  local realtime added_delay;

  `uvm_component_utils(reset_time_checker)

  covergroup resets with function sample(last_activity_e reason);
    option.per_instance = 1;
    option.comment = "LTSM-07, what the time in RESET was counted from";
    from: coverpoint reason {
      ignore_bins none = {LastActivityNone};

      // Pattern directly after a message, without a RESET in between, is an
      // error
      ignore_bins no_reset = {LastActivityMessage};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
    resets = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    if (!uvm_config_db #(virtual sideband_start_if)::get(
            this, "", "starts", sideband_start_vif))
      `uvm_fatal("missing_interface", "no sideband_start_if named starts")
  endfunction

  // Training that fails before its first message only shows in the status
  virtual task run_phase(uvm_phase phase);
    logic [3:0] last = RESET_CODE;
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         added_delay))
      added_delay = 0;
    fork
      watch_reset();
      watch_clock();
      watch_enable();
    join_none
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.link_state === RESET_CODE && last !== RESET_CODE)
        reset_entered = $realtime;
      if (control_vif.cb.link_state === RESET_CODE && last !== RESET_CODE &&
          control_vif.cb.reset === 0)
        start_time(had_linkerror ? LastActivityLinkError : LastActivityOtherState);
      last = control_vif.cb.link_state;
    end
  endtask

  // First reset starts with the run
  local task watch_reset();
    if (control_vif.reset === 0) reset_fell = $realtime;
    forever begin
      @(control_vif.reset);
      if (control_vif.reset === 0) reset_fell = $realtime;
      else begin
        reset_rose = $realtime;
        has_taken_reset = 0;
        is_cell_empty = 0;
      end
    end
  endtask

  local task watch_clock();
    forever begin
      @(control_vif.clock);
      if (control_vif.reset !== 1) continue;
      if (control_vif.clock === 1 && !has_taken_reset) begin
        has_taken_reset = 1;
        reset_taken = $realtime;
      end else if (control_vif.clock === 0 && has_taken_reset &&
                   !is_cell_empty) begin
        is_cell_empty = 1;
        cell_emptied = $realtime;
      end
    end
  endtask

  // The monitor reports only whole words, and a reset may leave part of one.
  // After a clock edge with the reset asserted nothing remains to be sent at
  // the next edge, even if the reset is already deasserted
  local task watch_enable();
    bit was_in_reset;
    bit is_reported;
    forever begin
      // Samples the value before the flops update at this edge
      @(posedge control_vif.clock);
      if (!was_in_reset) is_reported = 0;
      else if (sideband_start_vif.strobe_enable !== 0 && !is_reported) begin
        is_reported = 1;
        `uvm_error("packet_ends_before_reset", $sformatf(
            "expected no bit of the design in a reset, actual one %0t after %s",
            $realtime - reset_taken, "the clock that took it"))
      end
      was_in_reset = control_vif.reset === 1;
    end
  endtask

  local function void start_time(last_activity_e reason, realtime since = $realtime);
    this.reason = reason;
    reset_start = since;
  endfunction

  virtual function void write_event(layer_event t);
    if (t.now.pl_state_sts == StatusLinkError) had_linkerror = 1;
    if (t.kind == LayerEventResetEnded) start_time(LastActivityDomainReset);
    else if (t.kind == LayerEventStatusChanged &&
             t.past.pl_state_sts == StatusLinkError &&
             t.now.pl_state_sts == StatusReset) start_time(LastActivityLinkError);
  endfunction

  virtual function void write_packet(sideband_packet t);
    realtime sent = $realtime - added_delay;
    if (t.direction != SidebandDirectionToRemote) return;
    if (touches_reset(t.start_time)) begin
      judge_in_reset(t);
      return;
    end
    if (!t.is_clock_pattern && control_vif.link_state === RESET_CODE &&
        sent > reset_entered + SLACK) begin
      `uvm_error("packet_ends_before_reset", $sformatf(
          "expected its last bit before RESET, actual %0t after it: %s",
          sent - reset_entered, t.convert2string()))
      return;
    end

    // Only the added delay can cause a message of the last link this late
    if (reason != LastActivityNone && sent < reset_start) return;
    if (reason == LastActivityLinkError && !t.is_clock_pattern && is_finishing()) return;
    if (reason != LastActivityNone && (t.is_clock_pattern ||
        reason != LastActivityMessage)) judge();
    if (!t.is_clock_pattern) start_time(LastActivityMessage, sent);
  endfunction

  // Reset may have started and ended since the message started
  local function bit touches_reset(realtime began);
    return $realtime >= reset_rose &&
           (control_vif.reset !== 0 || began < reset_fell);
  endfunction

  local function void judge_in_reset(sideband_packet t);
    bit is_out_in_time = !is_cell_empty || $realtime <= cell_emptied;
    if (t.start_time < reset_rose && is_out_in_time &&
        (t.is_clock_pattern || !t.has_bad_parity())) ended_in_reset++;
    else
      `uvm_error("packet_ends_before_reset", $sformatf(
          {"expected no message while the design is in reset, actual ",
           "begun %0t and ended %0t after its start: %s"},
          t.start_time - reset_rose, $realtime - reset_rose,
          t.convert2string()))
  endfunction

  // RDI may leave LinkError while the design is still in TRAINERROR. The time
  // then counts from RESET, which restarts it
  local function bit is_finishing();
    if (control_vif.link_state === TRAINERROR_CODE) ended_in_trainerror++;
    else if (control_vif.link_state === RESET_CODE) ended_at_entry++;
    else return 0;
    return 1;
  endfunction

  local function void judge();
    realtime waited = $realtime - added_delay - PACKET_TIME - reset_start;
    resets.sample(reason);
    judging_log::note(get_name());
    times_checked++;
    if (waited < residency_minimum - SLACK)
      `uvm_error("reset_residency", $sformatf(
          "expected at least %0t in RESET, actual %0t after %s",
          residency_minimum, waited, reason.name()))
    reason = LastActivityNone;
    had_linkerror = 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("reset_times_summary", $sformatf(
        {"%0d checked, after LinkError %0d packets ended in TRAINERROR and ",
         "%0d as RESET began, %0d in a reset of the design"}, times_checked,
        ended_in_trainerror, ended_at_entry, ended_in_reset), UVM_LOW)
  endfunction
endclass
