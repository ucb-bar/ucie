typedef enum int {
  LinkStatusStateShown,
  LinkStatusRawFormatShown,
  LinkStatusExchangeSuccessShown,
  LinkStatusExchangeSuccessOfThisLink,
  LinkStatusChangeLogged,
  LinkStatusRetrainLogged,
  LinkStatusCorrectableInternalLogged,
  LinkStatusCorrectableMessageLogged,
  LinkStatusNonfatalMessageLogged,
  LinkStatusFatalMessageLogged,
  LinkStatusTimeoutLogged,
  LinkStatusTimeoutReasonLogged,
  LinkStatusInternalErrorLogged,
  LinkStatusInvalidExchangeLogged,
  LinkStatusOverflowLogged,
  LinkStatusCorrectableErrorShown,
  LinkStatusNonfatalErrorShown,
  LinkStatusFatalErrorShown,
  LinkStatusFirstFatalNamed,
  LinkStatusNoLogWithoutCause,
  LinkStatusOneSeverityShown
} link_status_rule_e;

// Compares the status registers that software reads with the events on the link
class link_status_checker extends adapter_checker #(link_status_rule_e);
  // One status bit, and the event that has to set it
  typedef struct {
    link_register      register;
    int unsigned       index;
    link_status_rule_e rule;
    logged_event       story;
  } logged_bit_s;

  uvm_analysis_imp_bus #(register_bus_item, link_status_checker) bus_imp;
  link_register_model model;
  parameter_exchange_checker exchange_checker;
  adapter_message_checker message_checker;
  mailbox_checker mailbox_judge;
  error_signal_checker signal_judge;

  protected logged_bit_s logged_bits[$];
  local logged_event stories[link_status_rule_e];

  // Link is up while RDI and FDI both are
  local timed_condition is_up;
  local timed_condition is_down;
  local bit exchange_had_failed;

  // `was_ended_by_reset` is set if only the reset of the controller has set
  // Link Status changed. `resets_logged` counts how often software read it like
  // that
  local bit was_ended_by_reset;
  int unsigned resets_logged;

  // Number of bits that had to be set as such a reset arrived. `causes_in_race`
  // counts those whose event was too shortly before the reset to be certain
  local int unsigned causes_at_reset;

  // Spec leaves it open whether the Adapter logs pl_error in Raw Format
  local bit word_error_is_open;
  local realtime word_error_at;
  local int unsigned word_errors[bit];
  local int unsigned causes_in_race;

  protected first_fatal_error first_fatal;

  // Error of the last few clocks. Software may be changing its severity at
  // the same time, and the spec doesn't define whether the old or the new one
  // counts
  typedef struct {
    int unsigned index;
    bit          is_fatal;
    realtime     at;
    bit [1:0]    was_owed;
    bit          was_clear;
    bit          has_changed;
  } fresh_error_s;
  local fresh_error_s fresh_errors[$];
  local int unsigned severity_races;

  // Only one error had such a change, so exactly one of the two bits is set
  protected bit owes_one_severity;
  local realtime one_severity_since;
  local int unsigned causes_then;

  // Another cause than a timeout made the Adapter raise lp_linkerror
  local realtime other_cause_at = -1s;
  local int unsigned doubtful_timeouts;

  typedef enum int {
    ExchangeIsAwaited,
    ExchangeHasFailed,
    ExchangeHasAgreed,
    ExchangeWaitsForActive,
    ExchangeAgreedBeforeRetrain,
    ExchangeGivenUp
  } exchange_e;

  // Errors that the PHY or a bad word reports, in the order of their enable
  // bits
  typedef enum int {
    ErrorReportCorrectable,
    ErrorReportNonfatal,
    ErrorReportFatal,
    ErrorReportBadWordAlone
  } error_report_e;
  localparam int unsigned REPORT_ENABLES[4] = '{16, 18, 20, 16};
  protected virtual phy_setting_if phy_setting_vif;

  // Link Status shows an error whether its report to the Protocol Layer is
  // enabled or not
  covergroup error_reports with function sample(error_report_e report,
                                                bit is_enabled);
    option.per_instance = 1;
    option.comment = "errors with and without the Protocol Layer's report";
    kind: coverpoint report;
    enabled: coverpoint is_enabled;
    each_way: cross kind, enabled;
  endgroup

  covergroup exchange_reads with function sample(exchange_e exchange);
    option.per_instance = 1;
    option.comment = "software reads how the parameter exchange went";
    states: coverpoint exchange;
  endgroup

  // Registers may name any one of these
  local adapter_timeout_s first_timeouts[$];

  // Timeouts of the last event. If software clears the bit at about the same
  // time and then reads it as set, these are the first ones since the clear
  local adapter_timeout_s last_timeouts[$];
  local realtime doubtful_at = -1s;
  local bit clear_met_timeout;

  `uvm_component_utils(link_status_checker)

  // Bit that software never clears is only checked for its first event, so
  // the number of reads alone doesn't show how much was checked
  local int unsigned times_set[link_status_rule_e];
  local int unsigned events_seen[link_status_rule_e];
  local bit was_seen_set[link_status_rule_e];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    exchange_reads = new();
    error_reports = new();
    is_up = timed_condition::type_id::create("is_up");
    is_down = timed_condition::type_id::create("is_down");
    first_fatal = first_fatal_error::type_id::create("first_fatal");
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_setting_if)::get(
            this, "", "phy_settings", phy_setting_vif))
      `uvm_fatal("no_interface", "no phy_setting_if named phy_settings")
  endfunction

  virtual function string rule_name(link_status_rule_e rule);
    return rule.name();
  endfunction

  // Model has been built by then
  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    log(model.link_status, LINK_STATUS_CHANGED, LinkStatusChangeLogged);
    log(model.link_status, CORRECTABLE_ERROR_SEEN, LinkStatusCorrectableErrorShown);
    log(model.link_status, NONFATAL_ERROR_SEEN, LinkStatusNonfatalErrorShown);
    log(model.link_status, FATAL_ERROR_SEEN, LinkStatusFatalErrorShown);
    log(model.correctable_status, ADAPTER_RETRAINED, LinkStatusRetrainLogged);
    log(model.correctable_status, CORRECTABLE_INTERNAL,
        LinkStatusCorrectableInternalLogged);
    log(model.correctable_status, CORRECTABLE_MESSAGE,
        LinkStatusCorrectableMessageLogged);
    log(model.uncorrectable_status, ADAPTER_TIMEOUT, LinkStatusTimeoutLogged);
    log(model.uncorrectable_status, RECEIVER_OVERFLOW, LinkStatusOverflowLogged);
    log(model.uncorrectable_status, INTERNAL_ERROR, LinkStatusInternalErrorLogged);
    log(model.uncorrectable_status, FATAL_MESSAGE, LinkStatusFatalMessageLogged);
    log(model.uncorrectable_status, NONFATAL_MESSAGE, LinkStatusNonfatalMessageLogged);
    log(model.uncorrectable_status, INVALID_EXCHANGE, LinkStatusInvalidExchangeLogged);
  endfunction

  local function void log(link_register register, int unsigned index,
                          link_status_rule_e rule);
    logged_event story = logged_event::type_id::create(rule.name());
    story.settling_time = cfg.reaction_time();
    stories[rule] = story;
    logged_bits.push_back('{register: register, index: index, rule: rule,
                            story: story});
  endfunction

  virtual function void restart();
    first_fatal.settling_time = cfg.reaction_time();
    if (link.registers_survived) outlast_reset();
    else begin
      fresh_errors.delete();
      owes_one_severity = 0;
      first_fatal.forget();
      first_timeouts.delete();
      clear_met_timeout = 0;
      foreach (stories[rule]) stories[rule].restart();
    end

    // Reset takes the link down, which counts as a status change
    if (!link.registers_survived) was_ended_by_reset = 0;
    else if (is_up.holds()) begin
      was_ended_by_reset = stories[LinkStatusChangeLogged].must_be_clear();
      stories[LinkStatusChangeLogged].note_cause();
    end
    is_up.restart();
    is_down.restart();
    is_down.set(1);
    exchange_had_failed = 0;
  endfunction

  // Logs are sticky, and the first error in them "does not change until SW
  // clears the corresponding" status bit. So a reset of the controller clears
  // nothing here
  local function void outlast_reset();
    realtime race_time =
        adapter_env_config::RESET_RACE_CLOCKS * cfg.clock_period;
    foreach (stories[rule]) begin
      causes_at_reset += 32'(stories[rule].is_owed());
      causes_in_race += 32'(stories[rule].outlast_reset(link.reset_began,
                                                        race_time));
    end
    first_fatal.outlast_reset(link.reset_began, race_time);
    if (!stories[LinkStatusTimeoutLogged].is_owed()) drop_timeouts();
    if (one_severity_since + race_time > link.reset_began) begin
      fresh_errors.delete();
      owes_one_severity = 0;
    end
  endfunction

  // Link reset by software holds "Link Status changed" at 0. The errors and
  // their logs are sticky, so it doesn't change them
  virtual function void note_register_event(adapter_register_event item);
    if (item.settings.fatal_error || item.settings.link_down_error)
      other_cause_at = $realtime;
    if (item.settings.link_reset == item.past_settings.link_reset) return;
    was_ended_by_reset = 0;
    if (item.settings.link_reset) stories[LinkStatusChangeLogged].hold_at_0();
    else stories[LinkStatusChangeLogged].let_go(
             adapter_env_config::RESET_RACE_CLOCKS * cfg.clock_period);
  endfunction

  local function void follow_link();
    bit both_up = !is_link_down(link.rdi) && !is_link_down(link.fdi);
    if (both_up == is_up.holds()) return;
    is_up.set(both_up);
    is_down.set(!both_up);
    was_ended_by_reset = 0;
    stories[LinkStatusChangeLogged].note_cause();
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    follow_link();
    if (link.rdi == StatusLinkError)
      note_uncorrectable(LinkStatusInternalErrorLogged, INTERNAL_ERROR);
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    follow_link();
    if (link.fdi != StatusRetrain) return;
    note_logged(LinkStatusRetrainLogged);
    stories[LinkStatusCorrectableErrorShown].note_cause();
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (item.kind == LayerEventErrorReported) note_phy_errors(item);
    if (item.kind == LayerEventLinkErrorRaised && !item.now.pl_error)
      if (item.now.pl_state_sts == StatusLinkError) note_possible_timeout();
      else note_timeouts();
  endfunction

  virtual function void note_fdi_event(layer_event item);
    if (item.kind == LayerEventLinkErrorRaised) other_cause_at = $realtime;
  endfunction

  local function void cover_report(error_report_e report);
    error_reports.sample(report, phy_setting_vif.given_driven[SettingWordReport]
                                                    [REPORT_ENABLES[report]]);
  endfunction

  // PHY's non-fatal error counts "in the same manner as when it received a
  // Sideband Non-Fatal Error Message". The handling of pl_error in Raw Format
  // is left to the Protocol Layer, but "the Adapter must only use pl_cerror". A
  // log "must treat the rising edge as a new event indication", so the rest of
  // a long pulse doesn't set a bit again that software has cleared meanwhile
  local function void note_phy_errors(layer_event item);
    layer_pins_s now = item.now;
    if (now.pl_cerror && !item.past.pl_cerror) begin
      cover_report(ErrorReportCorrectable);
      note_logged(LinkStatusCorrectableInternalLogged);
      stories[LinkStatusCorrectableErrorShown].note_cause();
    end
    if (now.pl_nferror && !item.past.pl_nferror) begin
      cover_report(ErrorReportNonfatal);
      note_uncorrectable(LinkStatusNonfatalMessageLogged, NONFATAL_MESSAGE);
    end
    if (now.pl_error && !item.past.pl_error) begin
      if (!now.pl_cerror) cover_report(ErrorReportBadWordAlone);
      note_word_error();
      first_fatal.forget();
      stories[LinkStatusInternalErrorLogged].note_possible_cause();
      stories[LinkStatusNonfatalErrorShown].note_possible_cause();
      stories[LinkStatusFatalErrorShown].note_possible_cause();
    end
    if (now.pl_trainerror && !item.past.pl_trainerror) begin
      cover_report(ErrorReportFatal);

      // Adapter may end the link for this error, whatever its severity
      other_cause_at = $realtime;
      note_uncorrectable(LinkStatusInternalErrorLogged, INTERNAL_ERROR);
    end
  endfunction

  // Only counted where no other event can have set the bit
  local function void note_word_error();
    if (!stories[LinkStatusInternalErrorLogged].must_be_clear()) return;
    word_error_is_open = 1;
    word_error_at = $realtime;
  endfunction

  local function void follow_word_error(register_bus_item item);
    if (!word_error_is_open ||
        item.start_time < word_error_at + cfg.reaction_time()) return;
    word_error_is_open = 0;
    if (!item.is_write && !stories[LinkStatusInternalErrorLogged].is_owed())
      word_errors[item.data[INTERNAL_ERROR]]++;
  endfunction

  // Adapter raises lp_linkerror for other reasons too, so it only counts as
  // a timeout if a wait was long enough. The registers keep the first one
  local function void note_timeouts();
    adapter_timeout_s found[$];
    list_open_timeouts(found);
    if (found.size() == 0) return;

    // If the wait may still be running, the other cause may be the reason
    if ($realtime - other_cause_at <= cfg.reaction_time() &&
        !has_overdue_wait()) begin
      doubtful_timeouts++;
      note_possible_timeout();
      return;
    end
    if (stories[LinkStatusTimeoutLogged].must_be_clear()) first_timeouts = found;
    else if (clear_met_timeout && !stories[LinkStatusTimeoutLogged].is_owed())
      first_timeouts = {first_timeouts, found};
    last_timeouts = found;
    note_uncorrectable(LinkStatusTimeoutLogged, ADAPTER_TIMEOUT);
  endfunction

  // Wait that no design may still have open, whatever other causes there are
  local function bit has_overdue_wait();
    adapter_timeout_s found[$];
    message_checker.list_timeouts(found, cfg.latest(cfg.handshake_timeout));
    return found.size() != 0 || exchange_checker.is_past_latest() ||
           mailbox_judge.has_lost_too_many();
  endfunction

  // RDI entered LinkError in the same clock, which ends every wait. The Adapter
  // may still have reported a timeout for one of them
  local function void note_possible_timeout();
    first_fatal.forget();
    doubtful_at = $realtime;
    if (!stories[LinkStatusTimeoutLogged].is_owed()) drop_timeouts();
    stories[LinkStatusTimeoutLogged].note_possible_cause();
    stories[LinkStatusNonfatalErrorShown].note_possible_cause();
    stories[LinkStatusFatalErrorShown].note_possible_cause();
  endfunction

  local function void drop_timeouts();
    first_timeouts.delete();
    clear_met_timeout = 0;
  endfunction

  // Bit is 1 after a clear only if a new event has set it
  local function void follow_timeout_clear(realtime since);
    realtime settled = since - cfg.reaction_time();
    drop_timeouts();
    if (!stories[LinkStatusTimeoutLogged].has_cause_since(settled) ||
        doubtful_at >= settled) return;
    clear_met_timeout = 1;
    first_timeouts = last_timeouts;
  endfunction

  // Sender continued without a credit, and the pins don't show whether the
  // buffer had room
  function void note_possible_overflow();
    first_fatal.forget();
    stories[LinkStatusOverflowLogged].note_possible_cause();
    stories[LinkStatusNonfatalErrorShown].note_possible_cause();
    stories[LinkStatusFatalErrorShown].note_possible_cause();
  endfunction

  // Only known much later, so it doesn't tell which error was first
  function void note_overflow();
    stories[LinkStatusOverflowLogged].note_cause();
  endfunction

  function bit has_overflow(realtime since);
    return stories[LinkStatusOverflowLogged].must_be_set(since) ||
           stories[LinkStatusOverflowLogged].was_seen();
  endfunction

  // Waits that are still open
  protected function void list_open_timeouts(ref adapter_timeout_s found[$]);
    message_checker.list_timeouts(found);
    if (exchange_checker.is_overdue())
      found.push_back('{reason: AdapterTimeoutExchange,
                        waited_for: AdapterWaitedForActive});
    if (mailbox_judge.may_have_lost_too_many())
      found.push_back('{reason: AdapterTimeoutRemoteAccess,
                        waited_for: AdapterWaitedForActive});
  endfunction

  // Hardware sets the bit "if the Adapter received" the message, in any state,
  // so a message during or after the end of the link counts as well
  virtual function void note_message(sideband_packet packet);
    if (exchange_checker.has_failed() && !exchange_had_failed)
      note_uncorrectable(LinkStatusInvalidExchangeLogged, INVALID_EXCHANGE);
    exchange_had_failed = exchange_checker.has_failed();
    if (packet.direction == SidebandDirectionToRemote) return;
    case (packet.message)
      SidebandMsgErrMsgCorrectable: begin
        note_logged(LinkStatusCorrectableMessageLogged);
        stories[LinkStatusCorrectableErrorShown].note_cause();
      end
      SidebandMsgErrMsgNonFatal:
        note_uncorrectable(LinkStatusNonfatalMessageLogged, NONFATAL_MESSAGE);
      SidebandMsgErrMsgFatal:
        note_uncorrectable(LinkStatusFatalMessageLogged, FATAL_MESSAGE);
      default: ;
    endcase
  endfunction

  // Error whose bit is already set causes no new report on the pins of FDI
  local function void note_logged(link_status_rule_e rule);
    foreach (logged_bits[i]) begin
      bit was_clear = logged_bits[i].story.must_be_clear();
      if (logged_bits[i].rule != rule) continue;
      logged_bits[i].story.note_cause();
      if (was_clear)
        signal_judge.note_error(logged_bits[i].register, logged_bits[i].index);
    end
  endfunction

  // Bits that may be set in a status register
  function bit [link_register::WORD_BITS-1:0] possible_bits(
      link_register register);
    foreach (logged_bits[i])
      if (logged_bits[i].register == register)
        possible_bits[logged_bits[i].index] =
            !logged_bits[i].story.must_be_clear();
  endfunction

  // Bits that must be set in it
  function bit [link_register::WORD_BITS-1:0] certain_bits(
      link_register register);
    foreach (logged_bits[i])
      if (logged_bits[i].register == register)
        certain_bits[logged_bits[i].index] =
            logged_bits[i].story.must_be_set($realtime);
  endfunction

  // Software selects the severity of each error
  local function void note_uncorrectable(link_status_rule_e rule,
                                         int unsigned index);
    bit [link_register::WORD_BITS-1:0] severity =
        model.uncorrectable_severity.get_mirrored_value();
    link_status_rule_e shown = shown_rule(severity[index]);
    bit [link_register::WORD_BITS-1:0] mask =
        model.uncorrectable_mask.get_mirrored_value();
    if (index != ADAPTER_TIMEOUT && severity[index] && !mask[index])
      other_cause_at = $realtime;
    remember_error(index, severity[index]);
    note_logged(rule);
    stories[shown].note_cause();
    first_fatal.note_error(index, severity[index]);
    fork
      watch_severity(index, severity[index]);
    join_none
  endfunction

  local function link_status_rule_e shown_rule(bit is_fatal);
    return is_fatal ? LinkStatusFatalErrorShown : LinkStatusNonfatalErrorShown;
  endfunction

  local function void remember_error(int unsigned index, bit is_fatal);
    fresh_error_s error;
    while (fresh_errors.size() != 0 &&
           $realtime - fresh_errors[0].at > cfg.reaction_time())
      void'(fresh_errors.pop_front());
    error.index = index;
    error.is_fatal = is_fatal;
    error.at = $realtime;
    error.was_owed = {stories[LinkStatusFatalErrorShown].is_owed(),
                      stories[LinkStatusNonfatalErrorShown].is_owed()};
    error.was_clear = stories[LinkStatusFatalErrorShown].must_be_clear() &&
                      stories[LinkStatusNonfatalErrorShown].must_be_clear();
    fresh_errors.push_back(error);
    owes_one_severity = 0;
  endfunction

  // Only a write that changes the severity of this error counts
  local task watch_severity(int unsigned index, bit is_fatal);
    realtime at = $realtime;
    do begin
      bit [link_register::WORD_BITS-1:0] severity;
      #(cfg.clock_period);
      severity = model.uncorrectable_severity.get_mirrored_value();
      if (severity[index] != is_fatal) begin
        foreach (fresh_errors[i])
          if (fresh_errors[i].index == index && fresh_errors[i].at == at)
            open_severity(i);
        return;
      end
    end while ($realtime - at <= cfg.reaction_time());
  endtask

  // Either of the two bits may show the error. A bit that another error
  // requires stays required
  local function void open_severity(int unsigned place);
    bit [1:0] is_owed = fresh_errors[0].was_owed;
    severity_races++;
    fresh_errors[place].has_changed = 1;
    foreach (fresh_errors[i])
      if (!fresh_errors[i].has_changed) is_owed[fresh_errors[i].is_fatal] = 1;
    for (int unsigned i = 0; i < 2; i++)
      if (!is_owed[i]) stories[shown_rule(i)].forget();
    first_fatal.forget();
    owes_one_severity = fresh_errors.size() == 1 && fresh_errors[0].was_clear;
    one_severity_since = fresh_errors[place].at;
    causes_then = count_severity_causes();
  endfunction

  local function int unsigned count_severity_causes();
    return stories[LinkStatusFatalErrorShown].causes +
           stories[LinkStatusNonfatalErrorShown].causes;
  endfunction

  // A later error sets a bit of its own
  protected function bit must_show_one_severity(realtime since);
    return owes_one_severity && count_severity_causes() == causes_then &&
           one_severity_since + cfg.reaction_time() < since;
  endfunction

  local function void judge_severity(register_bus_item item);
    bit is_fatal = item.data[FATAL_ERROR_SEEN];
    bit is_nonfatal = item.data[NONFATAL_ERROR_SEEN];
    if (!must_show_one_severity(item.start_time)) return;
    `AGENT_CHECK_RULE(LinkStatusOneSeverityShown, is_fatal ^ is_nonfatal,
                ("expected the error as fatal or as non-fatal, actual 0x%0h",
                 item.data))
    owes_one_severity = 0;
    stories[LinkStatusFatalErrorShown].settle(is_fatal);
    stories[LinkStatusNonfatalErrorShown].settle(is_nonfatal);
  endfunction

  // Number of times that each allowance was used
  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("word_error", $sformatf("pl_error logged %0d times, %s %0d",
                                      word_errors[1], "not logged",
                                      word_errors[0]), UVM_LOW)
    if (causes_at_reset != 0)
      `uvm_info("lost_in_reset", $sformatf("%0d of %0d causes left open",
                                           causes_in_race, causes_at_reset),
                UVM_LOW)
    foreach (times_set[rule])
      `uvm_info("logged_events",
                $sformatf("%s judged %0d times, for %0d events", rule.name(),
                          times_set[rule], events_seen[rule]), UVM_LOW)
    if (severity_races != 0)
      `uvm_info("severity_changed", $sformatf("%0d times as an error occurred",
                                              severity_races), UVM_LOW)
    if (doubtful_timeouts != 0)
      `uvm_info("timeout_in_doubt", $sformatf("%0d times beside another cause",
                                              doubtful_timeouts), UVM_LOW)
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    if (register == null || item.is_denied !== 0) return;
    if (register == model.link_status && !item.is_write) judge_severity(item);
    if (register == model.uncorrectable_status) follow_word_error(item);
    foreach (logged_bits[i])
      if (logged_bits[i].register == register)
        if (item.is_write) follow_clear(logged_bits[i], item);
        else judge_logged_bit(logged_bits[i], item);
    if (register == model.uncorrectable_status) follow_first_fatal(item);
    signal_judge.follow_causes();
    if (item.is_write) return;
    if (register == model.link_status) judge_link_status(item);
    if (register == model.header_log_2) judge_header_log(item);
  endfunction

  local function void follow_first_fatal(register_bus_item item);
    bit [link_register::WORD_BITS-1:0] severity =
        model.uncorrectable_severity.get_mirrored_value();
    if (!item.is_write)
      first_fatal.note_status(item.data, severity, item.start_time);
    else
      first_fatal.note_clear(item.byte_enable[0] ? item.data : 0, severity);
  endfunction

  // Error that lasts is a single event, so a bit that software has cleared
  // stays clear until the next event
  local function void follow_clear(logged_bit_s bits, register_bus_item item);
    if (!item.byte_enable[bits.index / link_register::BYTE_BITS] ||
        !item.data[bits.index]) return;
    if (bits.rule == LinkStatusTimeoutLogged) follow_timeout_clear(item.start_time);
    bits.story.clear(item.start_time);
    was_seen_set.delete(bits.rule);
    if (bits.rule == LinkStatusChangeLogged) was_ended_by_reset = 0;
    if (!(bits.rule inside {LinkStatusFatalErrorShown, LinkStatusNonfatalErrorShown})) return;
    fresh_errors.delete();
    owes_one_severity = 0;
  endfunction

  // Registers may show a cause shortly before the pins do, so a bit that
  // should be 0 is checked later
  local function void judge_logged_bit(logged_bit_s bits,
                                       register_bus_item item);
    int unsigned causes = bits.story.causes;
    if (item.data[bits.index] === 1)
      bits.story.note_read_of_1(item.start_time);
    if (bits.rule == LinkStatusChangeLogged && was_ended_by_reset &&
        bits.story.must_be_set(item.start_time)) begin
      resets_logged++;
      was_ended_by_reset = 0;
    end
    if (bits.story.must_be_set(item.start_time)) begin
      times_set[bits.rule]++;
      if (!was_seen_set.exists(bits.rule)) events_seen[bits.rule]++;
      was_seen_set[bits.rule] = 1;
      `AGENT_CHECK_RULE(bits.rule, item.data[bits.index] === 1,
                  ("expected bit %0d of %s set, actual 0x%0h", bits.index,
                   bits.register.get_name(), item.data))
    end else if (bits.story.must_be_clear() &&
             !bits.story.was_held_after(item.start_time))
      fork
        begin
          #(bits.story.settling_time);
          if (bits.story.causes == causes)
            `AGENT_CHECK_RULE(LinkStatusNoLogWithoutCause, item.data[bits.index] === 0,
                        ("expected no %s in bit %0d of %s, actual 0x%0h",
                         bits.rule.name(), bits.index,
                         bits.register.get_name(), item.data))
        end
      join_none
  endfunction

  local function bit was_steady(timed_condition other, realtime since);
    return !other.held_between(since - cfg.reaction_time(), $realtime);
  endfunction

  local function void judge_link_status(register_bus_item item);
    bit is_steadily_up = was_steady(is_down, item.start_time);
    if (is_steadily_up || was_steady(is_up, item.start_time))
      `AGENT_CHECK_RULE(LinkStatusStateShown, item.data[LINK_IS_UP] === is_steadily_up,
                  ("expected Link Status 0b%0b, actual 0x%0h", is_steadily_up,
                   item.data))
    if (is_steadily_up)
      `AGENT_CHECK_RULE(LinkStatusRawFormatShown, item.data[RAW_FORMAT_ENABLED] === 1 &&
                  item.data[STATUS_FORMAT_LSB +: FORMAT_BITS] === RAW_FORMAT,
                  ("expected Raw Format in Link Status, actual 0x%0h",
                   item.data))
  endfunction

  // "Hardware updates this bit to 1b after successful Parameter exchange with
  // remote Link partner, on every link training". So only the exchange of this
  // link counts, and not the state of the interfaces. The spec doesn't define
  // when the bit falls, so any value is accepted while RDI is down
  local function void judge_exchange(register_bus_item item);
    realtime settled = item.start_time - cfg.reaction_time();
    if (exchange_checker.completed_nothing()) exchange_reads.sample(ExchangeGivenUp);
    if (exchange_checker.agreed_since(settled) &&
        !exchange_checker.owes_success(settled))
      exchange_reads.sample(ExchangeWaitsForActive);
    if (exchange_checker.owes_success(settled)) begin
      exchange_reads.sample(exchange_checker.had_success_cut_off() ?
                            ExchangeAgreedBeforeRetrain : ExchangeHasAgreed);
      `AGENT_CHECK_RULE(LinkStatusExchangeSuccessShown, item.data[EXCHANGE_SUCCESSFUL] === 1,
                  ("expected a successful exchange shown, actual 0x%0h, %s",
                   item.data, exchange_checker.describe_exchange()))
    end
    if (item.data[EXCHANGE_SUCCESSFUL] === 1)
      exchange_checker.note_success_shown();
    if (lacks_agreement_since(item.start_time)) begin
      exchange_reads.sample(exchange_checker.has_failed() ? ExchangeHasFailed
                                                          : ExchangeIsAwaited);
      `AGENT_CHECK_RULE(LinkStatusExchangeSuccessOfThisLink,
                  item.data[EXCHANGE_SUCCESSFUL] === 0,
                  ("expected no success on this link yet, actual 0x%0h, %s",
                   item.data, exchange_checker.describe_exchange()))
    end
  endfunction

  local function void judge_header_log(register_bus_item item);
    judge_exchange(item);
    if (was_steady(is_down, item.start_time))
      `AGENT_CHECK_RULE(LinkStatusRawFormatShown,
                  item.data[LOG_FORMAT_LSB +: FORMAT_BITS] === RAW_FORMAT,
                  ("expected Raw Format in Header Log 2, actual 0x%0h",
                   item.data))
    if (first_fatal.is_known(item.start_time))
      `AGENT_CHECK_RULE(LinkStatusFirstFatalNamed, item.data[FIRST_FATAL_LSB +:
                  FIRST_FATAL_BITS] === first_fatal.index(),
                  ("expected bit %0d as the first fatal error, actual 0x%0h",
                   first_fatal.index(), item.data))
    if (shows_timeout(item.start_time))
      `AGENT_CHECK_RULE(LinkStatusTimeoutReasonLogged, names_first_timeout(item.data),
                  ("expected the timeout %p, actual 0x%0h", first_timeouts,
                   item.data))
  endfunction

  // RDI was up for a new link before the read began, and the two Adapters
  // haven't agreed yet or can't agree
  protected function bit lacks_agreement_since(realtime since);
    return exchange_checker.awaited_agreement_since(since -
                                                    cfg.crossing_time());
  endfunction

  // Reason is only defined while the bit is set
  protected function bit shows_timeout(realtime since);
    return first_timeouts.size() != 0 &&
           (stories[LinkStatusTimeoutLogged].must_be_set(since) ||
            stories[LinkStatusTimeoutLogged].was_seen());
  endfunction

  // Timeout occurred at about the same time as the clear of the previous
  // one
  protected function bit timeout_met_clear(realtime window);
    return stories[LinkStatusTimeoutLogged].met_clear(window);
  endfunction

  local function bit names_first_timeout(
      logic [link_register::WORD_BITS-1:0] header_log);
    foreach (first_timeouts[i])
      if (header_log[0 +: $bits(adapter_timeout_e)] ===
          first_timeouts[i].reason &&
          (first_timeouts[i].reason != AdapterTimeoutResponse ||
           header_log[LOG_RESPONSE_LSB +: $bits(adapter_waited_for_e)] ===
           first_timeouts[i].waited_for) &&
          (!(first_timeouts[i].reason inside {AdapterTimeoutResponse,
                                              AdapterTimeoutActiveEntry}) ||
           header_log[LOG_SECOND_STACK] === 0)) return 1;
    return 0;
  endfunction
endclass
