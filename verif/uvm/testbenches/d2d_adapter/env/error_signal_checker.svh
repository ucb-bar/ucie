typedef enum int {
  ErrorSignalSentForUnmaskedError,
  ErrorSignalSentOnce,
  ErrorSignalNotSentForMaskedError,
  ErrorSignalHasCause,
  ErrorSignalPhyNonfatalPassedUp,
  ErrorSignalFatalErrorEndsLink,
  ErrorSignalFatalEnds,
  ErrorSignalFatalReturns
} error_signal_rule_e;

typedef enum int {
  ErrorSignalCorrectable,
  ErrorSignalNonfatal,
  ErrorSignalFatal
} error_signal_e;

// State of the fatal pin for an error that must not raise it. The pin is a
// level, so an earlier error that raised it hides the effect of a later one
typedef enum int {
  FatalPinWasDown,
  FatalPinCameDown,
  FatalPinStayedUp,
  FatalPinRoseForEarlier,
  FatalPinHasOtherCause
} fatal_pin_e;

typedef enum int {
  LinkErrorRequestNew,
  LinkErrorRequestRepeated,
  LinkErrorRequestNone
} link_error_request_e;

// Checks which of the three error pins of FDI reports an error of the status
// registers. Software selects the pin by a mask and a severity
class error_signal_checker extends adapter_checker #(error_signal_rule_e);
  typedef bit [link_register::WORD_BITS-1:0] word_t;

  // Limit of the testbench, as the clock handshake may come first
  localparam int unsigned SIGNAL_CLOCKS = 500;

  // Testbench detects a timeout by the next action of the Adapter, a little
  // later than the registers
  localparam int unsigned LATE_CLOCKS = 8;

  uvm_analysis_imp_choice #(int unsigned, error_signal_checker) choice_imp;

  link_register_model model;
  register_value_checker value_checker;
  link_status_checker status_checker;
  link_hierarchy_checker hierarchy_checker;
  layer_link_status fdi_link;
  layer_link_status rdi_link;

  // Last time at which each pin was high, and last time at which an error was
  // routed to it
  local realtime last_seen[error_signal_e];
  local realtime last_live[error_signal_e];
  local bit was_live[error_signal_e];

  // Fatal pin stays high until FDI leaves LinkError
  protected bit is_fatal_up;
  local realtime last_link_error;

  // Last rise of the fatal pin, and whether an earlier fatal error still has no
  // rise of its own
  local realtime last_fatal_rise;
  local realtime last_fatal_fall;
  local realtime last_fatal_exit;

  // Start of the last LinkError request, and last exit of RDI from LinkError
  local realtime last_request;
  local realtime last_rdi_exit;
  local bit fatal_is_owed;
  local bit rose_for_earlier;
  local int unsigned pin_counts[fatal_pin_e];

  // Reset invalidates all pending checks
  local int unsigned generation;

  `uvm_component_utils(error_signal_checker)

  covergroup error_routes with function sample(
      bit is_correctable, int unsigned index, bit is_masked, bit is_fatal,
      bit has_link);
    option.per_instance = 1;
    option.comment = "ERG-03 to 05, error pins";
    uncorrectable: coverpoint index iff (!is_correctable) {
      bins timeout          = {ADAPTER_TIMEOUT};
      bins internal         = {INTERNAL_ERROR};
      bins fatal_message    = {FATAL_MESSAGE};
      bins nonfatal_message = {NONFATAL_MESSAGE};
      bins invalid_exchange = {INVALID_EXCHANGE};
    }
    correctable: coverpoint index iff (is_correctable) {
      bins retrained = {ADAPTER_RETRAINED};
      bins internal  = {CORRECTABLE_INTERNAL};
      bins message   = {CORRECTABLE_MESSAGE};
    }
    masked: coverpoint is_masked;
    severity: coverpoint is_fatal iff (!is_correctable);
    link_up: coverpoint has_link;
    each_uncorrectable: cross uncorrectable, masked, severity;
    each_correctable: cross correctable, masked;
    each_without_link: cross uncorrectable, link_up;
  endgroup

  // Software changed the mask or the severity while the error was still logged.
  // The spec only defines what the bits select, so a later rise has to match
  // the new values
  covergroup late_changes with function sample(bit is_signaled, bit is_fatal);
    option.per_instance = 1;
    option.comment = "mask cleared with the error still in the status";
    signaled: coverpoint is_signaled;
    severity: coverpoint is_fatal;
  endgroup

  covergroup fatal_pins with function sample(fatal_pin_e pin, bit is_masked);
    option.per_instance = 1;
    option.comment = "pl_trainerror, a level until LinkError ends";
    pin_state: coverpoint pin;
    masked: coverpoint is_masked;
    each_error: cross pin_state, masked;
  endgroup

  covergroup link_error_requests with function sample(
      link_error_request_e request);
    option.per_instance = 1;
    option.comment = "lp_linkerror of RDI after a fatal error";
    asked: coverpoint request {
      ignore_bins failed = {LinkErrorRequestNone};
    }
  endgroup

  // Level ends with LinkError, which FDI leaves a clock after RDI. An error
  // before that holds FDI in LinkError, so the exit of RDI is the reference for
  // the distance
  covergroup fatal_errors_at_exit with function sample(int clocks);
    option.per_instance = 1;
    option.comment = "pl_trainerror, an error as LinkError ends";
    clocks_behind_exit: coverpoint clocks { bins each[] = {[-3:3]}; }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    fatal_errors_at_exit = new();
    fatal_pins = new();
    link_error_requests = new();
    choice_imp = new("choice_imp", this);
    error_routes = new();
    late_changes = new();
  endfunction

  virtual function string rule_name(error_signal_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    bit was_fatal_up = is_fatal_up;
    generation++;
    is_fatal_up = 0;
    last_link_error = 0;
    last_fatal_rise = 0;
    last_fatal_exit = 0;
    last_fatal_fall = 0;
    last_request = 0;
    last_rdi_exit = 0;
    fatal_is_owed = 0;
    rose_for_earlier = 0;
    foreach (last_live[signal]) was_live[signal] = 0;
    follow_causes();

    // Reset takes FDI out of LinkError like any other exit
    if (was_fatal_up && link.registers_survived)
      fork
        judge_fatal_end($realtime);
      join_none
  endfunction

  // Errors that may be in the status and are routed to this pin. A setting
  // that changes at this moment counts with both values
  local function bit is_live(error_signal_e signal);
    word_t logged, shown, fatal;
    if (signal == ErrorSignalCorrectable) begin
      logged = status_checker.possible_bits(model.correctable_status);
      return (logged & maybe_clear(model.correctable_mask)) != 0;
    end
    logged = status_checker.possible_bits(model.uncorrectable_status);
    shown = logged & maybe_clear(model.uncorrectable_mask);
    if (signal == ErrorSignalNonfatal)
      return (shown & maybe_clear(model.uncorrectable_severity)) != 0;
    fatal = value_checker.is_steady(model.uncorrectable_severity, $realtime)
        ? model.uncorrectable_severity.get_mirrored_value() : '1;
    return (shown & fatal) != 0;
  endfunction

  local function word_t maybe_clear(link_register register);
    return value_checker.is_steady(register, $realtime)
        ? ~register.get_mirrored_value() : '1;
  endfunction

  // Called for every event that may start or end a cause
  function void follow_causes();
    error_signal_e signal = signal.first();
    repeat (signal.num()) begin
      bit live = is_live(signal);
      if (live || was_live.exists(signal) && was_live[signal])
        last_live[signal] = $realtime;
      if (signal == ErrorSignalFatal && live &&
          !(was_live.exists(signal) && was_live[signal]))
        fatal_is_owed = !is_fatal_up;
      was_live[signal] = live;
      signal = signal.next();
    end
    hierarchy_checker.fatal_error_stands = was_live[ErrorSignalFatal];
    if (last_live.exists(ErrorSignalFatal))
      hierarchy_checker.fatal_error_at = last_live[ErrorSignalFatal];
  endfunction

  local function bit had_cause(error_signal_e signal, realtime since);
    return last_live.exists(signal) && last_live[signal] >= since ||
           was_live.exists(signal) && was_live[signal];
  endfunction

  local function bit was_seen(error_signal_e signal, realtime since);

    // Pin that fell before the error or with it gives no information on it
    if (signal == ErrorSignalFatal)
      return is_fatal_up || last_fatal_fall > since ||
             last_fatal_rise != 0 &&
             last_fatal_rise >= since - LATE_CLOCKS * cfg.clock_period;
    return last_seen.exists(signal) &&
           last_seen[signal] >= since - LATE_CLOCKS * cfg.clock_period;
  endfunction

  virtual function void note_fdi_event(layer_event item);
    if (item.kind == LayerEventErrorReported) note_error_pins(item);
  endfunction

  protected virtual function void note_error_pins(layer_event item);
    if (item.now.pl_cerror) note_signal(ErrorSignalCorrectable);
    if (item.now.pl_nferror) note_signal(ErrorSignalNonfatal);
    if (item.now.pl_trainerror && !item.past.pl_trainerror) begin
      is_fatal_up = 1;
      last_fatal_rise = $realtime;
      rose_for_earlier = fatal_is_owed && had_cause(
          ErrorSignalFatal, $realtime - SIGNAL_CLOCKS * cfg.clock_period);
      fatal_is_owed = 0;
      note_signal(ErrorSignalFatal);
    end
  endfunction

  protected function void note_signal(error_signal_e signal);
    last_seen[signal] = $realtime;
    fork
      judge_cause(signal, $realtime - SIGNAL_CLOCKS * cfg.clock_period);
    join_none
  endfunction

  local task judge_cause(error_signal_e signal, realtime since);
    int unsigned started_in = generation;
    #(LATE_CLOCKS * cfg.clock_period);
    if (generation != started_in) return;
    follow_causes();
    `AGENT_CHECK_RULE(ErrorSignalHasCause, had_cause(signal, since),
                ("expected no error on FDI without one that software lets %s",
                 {"through, actual ", signal.name()}))
  endtask

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (from == StatusLinkError) last_fatal_exit = $realtime;
    if (from != StatusLinkError || !is_fatal_up) return;
    is_fatal_up = 0;
    last_fatal_fall = $realtime;
    fork
      judge_fatal_end($realtime);
    join_none
  endfunction

  // It "stays asserted until FDI exits the LinkError state to Reset state". An
  // error that is still in the status may keep it high
  local task judge_fatal_end(realtime since);
    int unsigned started_in = generation;
    #(LATE_CLOCKS * cfg.clock_period);
    if (generation != started_in) return;
    follow_causes();
    if (!had_cause(ErrorSignalFatal, since))
      `AGENT_CHECK_RULE(ErrorSignalFatalEnds, !is_fatal_pin_up(),
                  ("expected pl_trainerror 0 after LinkError, actual 1"))
  endtask

  protected virtual function bit is_fatal_pin_up();
    return fdi_link.shows_training_error;
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (from != StatusLinkError) return;
    last_link_error = $realtime;
    last_rdi_exit = $realtime;
  endfunction

  // RDI has entered LinkError or a request for it was raised since then. A
  // request that an earlier error raised and that is still high counts for this
  // error too
  protected virtual function link_error_request_e link_error_request(
      realtime since);
    if (link.rdi == StatusLinkError ||
        last_link_error >= since - LATE_CLOCKS * cfg.clock_period)
      return LinkErrorRequestNew;
    return rdi_link.asks_linkerror ? LinkErrorRequestRepeated
                                   : LinkErrorRequestNone;
  endfunction

  // "The Adapter must OR any internally detected errors with pl_nferror on RDI
  // and forward the result on FDI", so no mask applies here
  virtual function void note_rdi_event(layer_event item);
    if (item.kind == LayerEventLinkErrorRaised) begin
      last_link_error = $realtime;
      last_request = $realtime;
    end
    if (item.kind != LayerEventErrorReported || !item.now.pl_nferror) return;
    last_live[ErrorSignalNonfatal] = $realtime;
    if (item.past.pl_nferror) return;
    fork
      judge_phy_error($realtime);
    join_none
  endfunction

  local task judge_phy_error(realtime since);
    int unsigned started_in = generation;
    #(SIGNAL_CLOCKS * cfg.clock_period);
    if (generation == started_in)
      `AGENT_CHECK_RULE(ErrorSignalPhyNonfatalPassedUp,
                  was_seen(ErrorSignalNonfatal, since),
                  ("expected pl_nferror on FDI after the one on RDI, %s",
                   "actual none"))
  endtask

  // Hardware logs an error whose status bit was 0
  virtual function void note_error(link_register status, int unsigned index);
    follow_causes();
    fork
      judge_error(status == model.correctable_status, index, $realtime,
                  !is_link_down(link.rdi));
    join_none
  endfunction

  // Only checked where software left mask and severity unchanged long enough
  // before and after
  local task judge_error(bit is_correctable, int unsigned index,
                         realtime since, bit has_link);
    link_register mask = is_correctable ? model.correctable_mask
                                        : model.uncorrectable_mask;
    int unsigned started_in = generation;
    realtime steady_from = since - cfg.reaction_time();
    bit is_masked, is_fatal;
    bit was_fatal_up = is_fatal_up;
    error_signal_e wanted;
    #(cfg.reaction_time());
    if (generation != started_in ||
        !value_checker.is_steady(mask, steady_from) ||
        !value_checker.is_steady(model.uncorrectable_severity, steady_from))
      return;
    is_masked = mask.get_mirrored_value() >> index;
    is_fatal = model.uncorrectable_severity.get_mirrored_value() >> index;
    is_fatal &= !is_correctable;
    wanted = is_correctable ? ErrorSignalCorrectable
                            : is_fatal ? ErrorSignalFatal : ErrorSignalNonfatal;
    if (!is_masked && is_fatal) begin
      // Rounded, minus one as FDI follows RDI by a clock
      int clocks = $floor((since - last_rdi_exit) / cfg.clock_period + 0.5);
      clocks--;
      fatal_errors_at_exit.sample(clocks);
      `uvm_info("fatal_at_exit", $sformatf(
          "%0d clocks behind it, with the pin up 0b%0b", clocks, was_fatal_up),
          UVM_HIGH)
      judge_pin_after_exit(index, since);
    end
    #(SIGNAL_CLOCKS * cfg.clock_period - cfg.reaction_time());
    if (generation != started_in) return;
    error_routes.sample(is_correctable, index, is_masked, is_fatal, has_link);
    if (!is_masked) judge_signaled(wanted, index, since);
    judge_others(is_masked, wanted, index, since);
    if (is_masked || wanted != ErrorSignalFatal)
      judge_fatal_pin(is_masked, index, since, was_fatal_up);
  endtask

  local function void judge_signaled(error_signal_e wanted, int unsigned index,
                                      realtime since);
    `AGENT_CHECK_RULE(ErrorSignalSentForUnmaskedError,
                was_seen(wanted, since),
                ("expected %s for status bit %0d within %0d clocks, %s",
                 wanted.name(), index, SIGNAL_CLOCKS,
                 "the testbench's own limit, actual none"))
    if (wanted == ErrorSignalFatal) begin
      link_error_request_e request = link_error_request(since);
      link_error_requests.sample(request);
      `AGENT_CHECK_RULE(ErrorSignalFatalErrorEndsLink, request != LinkErrorRequestNone,
                  ("expected LinkError for fatal status bit %0d, actual %s",
                   index, status_name(link.rdi)))
    end
  endfunction

  // Pin of an earlier error may fall just after this one. If the Adapter
  // then requests LinkError again it does so for this error, so the pin has to
  // rise again. This is checked before that LinkError ends as well
  local function void judge_pin_after_exit(int unsigned index, realtime since);
    if (last_fatal_exit < since || last_request <= last_fatal_exit ||
        last_fatal_exit - since > LATE_CLOCKS * cfg.clock_period) return;
    `AGENT_CHECK_RULE(ErrorSignalFatalReturns, last_fatal_rise > last_fatal_exit,
                ("expected pl_trainerror again for status bit %0d, %s", index,
                 "actual 0 since LinkError ended"))
  endfunction

  // Pin that another error may also have raised gives no information. That
  // error counts from the same time as the pin
  local function void judge_others(bit is_masked, error_signal_e wanted,
                                   int unsigned index, realtime since);
    error_signal_rule_e rule = is_masked ? ErrorSignalNotSentForMaskedError
                                         : ErrorSignalSentOnce;
    error_signal_e signal = signal.first();
    repeat (signal.num()) begin
      if (signal != ErrorSignalFatal && (is_masked || signal != wanted) &&
          !had_cause(signal, since - LATE_CLOCKS * cfg.clock_period))
        `AGENT_CHECK_RULE(rule, !was_seen(signal, since),
                    ("expected no %s for status bit %0d, actual one",
                     signal.name(), index))
      signal = signal.next();
    end
  endfunction

  // Only a rise belongs to this error, as the level may come from a much
  // earlier one. ErrorSignalHasCause requires a cause for each rise, and the
  // level has to end with LinkError
  local function void judge_fatal_pin(bit is_masked, int unsigned index,
                                      realtime since, bit was_up);
    realtime earliest = since - LATE_CLOCKS * cfg.clock_period;
    bit has_risen = last_fatal_rise != 0 && last_fatal_rise >= earliest;
    error_signal_rule_e rule = is_masked ? ErrorSignalNotSentForMaskedError
                                         : ErrorSignalSentOnce;
    fatal_pin_e pin;
    if (had_cause(ErrorSignalFatal, earliest)) pin = FatalPinHasOtherCause;
    else if (has_risen && rose_for_earlier) pin = FatalPinRoseForEarlier;
    else if (has_risen || !was_up) pin = FatalPinWasDown;
    else pin = is_fatal_up ? FatalPinStayedUp : FatalPinCameDown;
    fatal_pins.sample(pin, is_masked);
    pin_counts[pin]++;
    if (pin inside {FatalPinWasDown, FatalPinCameDown})
      `AGENT_CHECK_RULE(rule, !has_risen,
                  ("expected no ErrorSignalFatal for status bit %0d, actual one",
                   index))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    foreach (pin_counts[pin])
      `uvm_info("fatal_pin", $sformatf("%s at %0d errors", pin.name(),
                                       pin_counts[pin]), UVM_LOW)
  endfunction

  // Software has completed a write to the mask or the severity
  virtual function void write_choice(int unsigned old_mask);
    word_t logged = status_checker.certain_bits(model.uncorrectable_status);
    word_t let_go = logged & old_mask &
                    ~model.uncorrectable_mask.get_mirrored_value();
    word_t severity = model.uncorrectable_severity.get_mirrored_value();
    follow_causes();
    if (let_go == 0) return;
    fork
      follow_late_change((let_go & severity) != 0, $realtime);
    join_none
  endfunction

  local task follow_late_change(bit is_fatal, realtime since);
    int unsigned started_in = generation;
    bit is_signaled;
    #(SIGNAL_CLOCKS * cfg.clock_period);
    if (generation != started_in) return;
    is_signaled = was_seen(is_fatal ? ErrorSignalFatal : ErrorSignalNonfatal, since);
    late_changes.sample(is_signaled, is_fatal);
    `uvm_info("late_change", $sformatf(
        "a mask cleared behind a logged error, fatal 0b%0b, signaled 0b%0b",
        is_fatal, is_signaled), UVM_LOW)
  endtask
endclass
