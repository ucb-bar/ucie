// Checks the pattern with which the design starts its sideband. "Sideband
// pattern detection is considered successful if 128 UI clock pattern is
// detected", which is two consecutive patterns of the remote. The design then
// sends four more iterations and reports that it is out of reset. Until then
// the design sends the pattern for 1 ms and is silent for the next. The message
// repeats until the message of the remote arrives, because the remote may have
// missed the first ones. After that the design stops, except for one message
// that it had already queued.
//
// Remote's message may arrive while the four iterations are still being
// sent. "Until it detects the same message" doesn't refer to the design's own
// first message, so the design may stop after one. That one always has to be
// sent, because the remote waits for it
class start_pattern_checker extends uvm_subscriber #(sideband_packet);
  localparam int unsigned PATTERNS_IN_A_ROW = 2;
  localparam int unsigned ROUNDS = 4;

  // Second pattern is complete only with the low time after it. An
  // iteration of the design that starts before that can't depend on it, and
  // neither can the one on the wire
  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam int unsigned LOW_UI = 32;
  localparam realtime FINDING_TIME = LOW_UI * SIDEBAND_UI;

  localparam realtime PATTERN_TIME = 80ns;
  localparam realtime ROUND_TIME = 120ns;

  // Design's timers may run for up to 1.5 times the limit
  localparam real LATEST_SHARE = 1.5;

  // No register sets this time, unlike the limits of the states
  localparam realtime STRETCH_TIME = 1ms;

  // Spec defines no time between two of these messages, so this is a limit
  // of the testbench. Four messages would fit into the gap
  localparam realtime LONGEST_CALL_GAP = 500ns;

  // Design stops once it has detected the remote's message, and messages
  // that it had queued before are still sent. In cycles of the design, each as
  // long as one UI, the last of these precedes the sum of:
  // - Delay of the word through the Receiver, 16 cycles from the last bit
  // - Parity check and the transition that ends the sending, one cycle each
  // - Low time after the design's previous message, if that message has
  //   just been sent
  // - Delay through the Transmitter to the first bit, with one cycle to
  //   accept the word, one to load it and one to the pins
  //
  // The five cycles for the decision and the output are pipeline stages of this
  // design, so an additional stage requires a new value here
  localparam int unsigned RECEIVE_CLOCKS = 16;
  localparam int unsigned DECISION_CLOCKS = 2;
  localparam int unsigned TRANSMIT_CLOCKS = 3;
  localparam realtime LATEST_CALL =
      (RECEIVE_CLOCKS + DECISION_CLOCKS + LOW_UI + TRANSMIT_CLOCKS) *
      SIDEBAND_UI;
  localparam int unsigned CALLS_AFTER_MOST = 1;

  localparam logic [3:0] SBINIT_CODE = 1;
  local virtual control_if control_vif;

  int unsigned starts_checked;
  int unsigned stretches_checked;

  local int unsigned in_a_row;
  local realtime last_received;
  local bit is_detected;

  // Times in the current SBINIT
  local bit is_starting;
  local realtime local_start;
  local realtime stretch_start;
  local realtime local_end;

  // Iterations of the design since the remote's pattern was detectable, and
  // those that started once the pattern can't have been missed
  local int unsigned rounds_since;
  local int unsigned received_completely;
  local realtime found_at;
  local int unsigned rounds_late;

  // Out-of-reset messages of the design in one SBINIT, up to the first one of
  // the remote that started after the design's
  int unsigned calls_checked;
  local bit is_calling;
  local bit is_called;
  local realtime first_call;
  local realtime last_call_end;
  local realtime called_at;

  // Messages of the remote before the design's first one, after the remote's
  // pattern in this SBINIT
  local bit has_pattern;
  local bit is_called_early;
  local int unsigned received_after_early;
  int unsigned early_calls;

  // Used only by an injected fault
  static bit has_early_call;

  // Messages of the design that started after the end of the remote's message
  local int unsigned calls_after;
  int unsigned calls_followed;
  local realtime latest_call;

  // Delay of the design's sideband that an injected message fault adds
  local realtime sideband_delay;

  `uvm_component_utils(start_pattern_checker)

  covergroup stays with function sample(bit is_early, bit remote_continues);
    option.per_instance = 1;
    option.comment = "SBINIT, the remote's {Out of Reset} before the design's";
    early: coverpoint is_early;
    continues: coverpoint remote_continues;
    both: cross early, continues;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    stays = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  // Each SBINIT starts with a separate pattern
  virtual task run_phase(uvm_phase phase);

    // Build with injected faults sets it after time 0
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         sideband_delay))
      sideband_delay = 0;
    forever begin
      @(control_vif.link_state);
      if (is_calling && !is_called) check_call_gap("the end of SBINIT");
      if (is_calling) stays.sample(is_called_early, received_after_early > 0);
      is_calling = 0;
      has_pattern = 0;
      is_called_early = 0;
      has_early_call = 0;
      received_after_early = 0;
      if (control_vif.link_state === SBINIT_CODE) is_starting = 0;
    end
  endtask

  virtual function void write(sideband_packet t);
    if (t.direction == SidebandDirectionFromRemote) hear(t);
    else if (t.is_clock_pattern) note_local_round();
    else if (t.message == SidebandMsgSbInitOutOfReset) begin
      check_start();
      note_local_call(t);
    end
    else begin
      if (t.message == SidebandMsgSbInitDoneReq && control_vif.link_state === SBINIT_CODE)
        check_called();
      is_detected = 0;
      is_starting = 0;
    end
  endfunction

  // Message on the wire at the end of the remote's message isn't a new one.
  // The spec allows no second one after that, regardless of the gap
  local function void note_local_call(sideband_packet t);
    if (control_vif.link_state !== SBINIT_CODE) return;
    if (!is_calling) begin
      is_calling = 1;
      is_called = 0;
      first_call = t.start_time;
    end else if (!is_called) check_call_gap("the next one", t.start_time);
    else if (t.start_time - sideband_delay > called_at)
      judge_call_after(t.start_time - sideband_delay - called_at);
    calls_checked++;
    last_call_end = $realtime;
  endfunction

  local function void judge_call_after(realtime waited);
    calls_after++;
    calls_followed++;
    if (waited > latest_call) latest_call = waited;
    if (calls_after > CALLS_AFTER_MOST || waited > LATEST_CALL)
      `uvm_error("start_pattern_stops", $sformatf(
          {"expected %0d {SBINIT Out of Reset} at most after the remote's, ",
           "within %0t, actual number %0d after %0t"},
          CALLS_AFTER_MOST, LATEST_CALL, calls_after, waited))
  endfunction

  local function void check_called();
    judging_log::note(get_name());
    if (!is_calling)
      `uvm_error("start_pattern_before_done", $sformatf(
          "expected {SBINIT Out of Reset} before {SBINIT done req}%s, %s",
          is_called_early ? ", after an early one of the remote" : "",
          "actual none"))
  endfunction

  local function void note_remote_call(sideband_packet t);
    if (!counts_for_design(t)) return;
    if (!is_calling && has_pattern && control_vif.link_state === SBINIT_CODE) begin
      is_called_early = 1;
      has_early_call = 1;
      early_calls++;
    end
    if (!is_calling || is_called || t.start_time < first_call) return;
    check_call_gap("the remote's");
    is_called = 1;
    calls_after = 0;
    called_at = $realtime;
  endfunction

  // Message of the design on the wire at that time ends the gap
  local function void check_call_gap(string what, realtime gap_end = $realtime);
    if (is_called_early) return;
    if (gap_end - last_call_end > LONGEST_CALL_GAP + sideband_delay)
      `uvm_error("start_pattern_repeats", $sformatf(
          "expected {SBINIT Out of Reset} again until %s, actual none for %0t",
          what, gap_end - last_call_end))
  endfunction

  local function void hear(sideband_packet t);
    bit follows = $realtime - last_received < ROUND_TIME + PATTERN_TIME;
    if (is_called_early && !t.is_clock_pattern) received_after_early++;
    if (t.message == SidebandMsgSbInitOutOfReset && !t.is_clock_pattern)
      note_remote_call(t);
    last_received = $realtime;
    in_a_row = t.is_clock_pattern ? in_a_row + 1 : 0;
    if (in_a_row >= PATTERNS_IN_A_ROW) begin
      is_detected = 1;
      has_pattern = control_vif.link_state === SBINIT_CODE;
    end

    // Detected pattern stays detected, regardless of the following messages
    // of the remote
    if ((!t.is_clock_pattern || !follows) && received_completely < PATTERNS_IN_A_ROW)
      received_completely = 0;
    if (t.is_clock_pattern && is_starting &&
        $realtime - PATTERN_TIME >= local_start - sideband_delay) begin
      received_completely++;
      if (received_completely == PATTERNS_IN_A_ROW) found_at = $realtime;
    end
  endfunction

  local function void note_local_round();
    realtime start = $realtime - PATTERN_TIME;
    if (!is_starting) begin_stay(start);
    else if (start - local_end > ROUND_TIME && !is_detected)
      check_stretch(start);
    local_end = $realtime;
    if (is_detected) rounds_since++;
    if (received_completely >= PATTERNS_IN_A_ROW &&
        start - sideband_delay > found_at + FINDING_TIME) rounds_late++;
  endfunction

  local function void begin_stay(realtime start);
    is_starting = 1;
    local_start = start;
    stretch_start = start;
    rounds_since = 0;
    rounds_late = 0;
    received_completely = 0;
  endfunction

  local function void check_stretch(realtime start);
    judging_log::note(get_name());
    stretches_checked++;
    judge_part("the pattern", local_end - stretch_start, ROUND_TIME);
    judge_part("silence", start - local_end, 0);
    stretch_start = start;
  endfunction

  // Low time of the last iteration still belongs to the pattern, and the
  // silence must not be shortened
  local function void judge_part(string what, realtime seen, realtime missing);
    if (seen < STRETCH_TIME - missing ||
        seen > STRETCH_TIME * LATEST_SHARE + ROUND_TIME)
      `uvm_error("pattern_starts_and_ends", $sformatf(
          "expected %s for %0t, actual %0t", what, STRETCH_TIME, seen))
  endfunction

  local function void check_start();
    judging_log::note(get_name());
    starts_checked++;
    if (!is_detected)
      `uvm_error("start_after_pattern", $sformatf(
          "expected %0d patterns in a row first, actual fewer",
          PATTERNS_IN_A_ROW))
    if (!is_starting) return;
    is_starting = 0;
    `uvm_info("start_pattern_iterations", $sformatf(
        "%0d since the pattern was there, %0d of them started after it",
        rounds_since, rounds_late), UVM_LOW)
    if (rounds_since < ROUNDS)
      `uvm_error("iterations_sufficient", $sformatf(
          "expected at least %0d more rounds, actual %0d", ROUNDS,
          rounds_since))
    if (rounds_late > ROUNDS)
      `uvm_error("iterations_after_pattern", $sformatf(
          "expected at most %0d rounds that start later than %0t, actual %0d",
          ROUNDS, found_at + FINDING_TIME, rounds_late))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("start_patterns", $sformatf(
        "%0d starts, %0d stretches of the pattern and %0d calls checked",
        starts_checked, stretches_checked, calls_checked), UVM_LOW)
    `uvm_info("start_patterns_after_response", $sformatf(
        "%0d began after the remote's, at most %0t after it",
        calls_followed, latest_call), UVM_LOW)
    `uvm_info("early_start_patterns", $sformatf("%0d of the remote before the design's",
                                       early_calls), UVM_LOW)
  endfunction
endclass
