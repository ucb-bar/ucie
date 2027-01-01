// Checker of the status registers with a planted fault. It reads them with one
// error, as if the design had shown it
class faulty_status_checker extends link_status_checker;
  local register_fault fault;
  local virtual phy_fault_if phy_fault_vif;

  // Time at which the PHY's pulse was last high, and the bits that were cleared
  // during it
  local realtime last_pulse[link_status_rule_e];
  local bit is_logged_again[link_status_rule_e];

  // Bits cleared with RDI still in LinkError, and a timeout cleared while the
  // Adapter still waits
  local bit outlasts_clear[link_status_rule_e];
  local bit waits_after_clear;

  // Protocol Layer has reported an error since software cleared the bit
  local bit was_reported;

  local int unsigned given_up_before;

  // Last value of Header Log 2
  typedef bit [link_register::WORD_BITS-1:0] word_t;
  localparam int unsigned REASON_BITS = $bits(adapter_timeout_e);
  localparam int unsigned RACE_CLOCKS = 8;
  local word_t old_log;

  `uvm_component_utils(faulty_status_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
    if (!uvm_config_db #(virtual phy_fault_if)::get(this, "", "phy_faults",
                                                    phy_fault_vif))
      `uvm_fatal("no_interface", "no phy_fault_if named phy_faults")
    phy_fault_vif.logs_error_at_reset =
        fault.kind == RegisterFaultLogsErrorAtReset;
  endfunction

  virtual function void restart();
    if (fault.kind == RegisterFaultLogsErrorAtReset && link.registers_survived)
      foreach (logged_bits[i])
        if (logged_bits[i].rule == LinkStatusInternalErrorLogged)
          fault.moments += 32'(logged_bits[i].story.must_be_clear());
    super.restart();
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever @(posedge phy_setting_vif.reports_correctable) was_reported = 1;
    join_none
    super.run_phase(phase);
  endtask

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    if (item.is_write && item.is_denied === 0 && register != null)
      note_clear(item, register);
    if (!item.is_write && item.is_denied === 0 && register != null)
      spoil(changed, register);
    super.write_bus(changed);
  endfunction

  virtual function void note_rdi_event(layer_event item);
    super.note_rdi_event(item);
    if (item.kind != LayerEventErrorReported) return;
    if (item.now.pl_cerror)
      last_pulse[LinkStatusCorrectableInternalLogged] = $realtime;
    if (item.now.pl_nferror) last_pulse[LinkStatusNonfatalMessageLogged] = $realtime;
  endfunction

  local function void note_clear(register_bus_item item,
                                 link_register register);
    foreach (logged_bits[i])
      if (logged_bits[i].register == register && item.data[logged_bits[i].index]
          && item.byte_enable[logged_bits[i].index / link_register::BYTE_BITS])
      begin
        is_logged_again[logged_bits[i].rule] =
            last_pulse.exists(logged_bits[i].rule) &&
            $realtime - last_pulse[logged_bits[i].rule] <= cfg.clock_period;
        if (logged_bits[i].rule == LinkStatusCorrectableErrorShown) was_reported = 0;
        outlasts_clear[logged_bits[i].rule] = link.rdi == StatusLinkError;
        if (logged_bits[i].rule == LinkStatusTimeoutLogged)
          waits_after_clear = has_open_wait() && item.data[ADAPTER_TIMEOUT];
      end
  endfunction

  local function bit has_open_wait();
    adapter_timeout_s found[$];
    list_open_timeouts(found);
    return found.size() != 0;
  endfunction

  local function void spoil(register_bus_item changed, link_register register);
    foreach (logged_bits[i])
      if (logged_bits[i].register == register)
        spoil_log(changed, logged_bits[i]);
    if (register == model.link_status &&
        fault.kind inside {RegisterFaultShowsNoSeverity, RegisterFaultShowsBothSeverities} &&
        must_show_one_severity(changed.start_time)) begin
      changed.data[FATAL_ERROR_SEEN] = fault.kind == RegisterFaultShowsBothSeverities;
      changed.data[NONFATAL_ERROR_SEEN] = fault.kind == RegisterFaultShowsBothSeverities;
      fault.moments++;
    end
    if (register == model.link_status) begin
      if (fault.kind == RegisterFaultInvertsLinkState) begin
        changed.data[LINK_IS_UP] ^= 1;
        fault.moments++;
      end
      if (fault.kind == RegisterFaultChangesFormat) begin
        changed.data[STATUS_FORMAT_LSB] ^= 1;
        fault.moments += changed.data[LINK_IS_UP];
      end
    end
    if (register == model.header_log_2) begin
      if (fault.kind == RegisterFaultHidesExchange) begin
        fault.moments += changed.data[EXCHANGE_SUCCESSFUL];
        changed.data[EXCHANGE_SUCCESSFUL] = 0;
      end
      if (fault.kind == RegisterFaultHidesExchangeAfterRetrain &&
          exchange_checker.had_success_cut_off()) begin
        fault.moments += exchange_checker.owes_success(
            changed.start_time - cfg.reaction_time());
        changed.data[EXCHANGE_SUCCESSFUL] = 0;
      end
      if (fault.kind == RegisterFaultShowsOldExchange) begin
        fault.moments += lacks_agreement_since(changed.start_time);
        changed.data[EXCHANGE_SUCCESSFUL] = 1;
      end

      // Late message of the remote for an abandoned link counts for the next
      // one
      if (fault.kind == RegisterFaultCountsLateAdvertisement) begin
        if (exchange_checker.exchanges_given_up != given_up_before &&
            !exchange_checker.completed_nothing()) begin
          fault.moments += lacks_agreement_since(changed.start_time);
          changed.data[EXCHANGE_SUCCESSFUL] = 1;
        end
        if (exchange_checker.agreed_since($realtime))
          given_up_before = exchange_checker.exchanges_given_up;
      end
      if (fault.kind == RegisterFaultShowsFailedExchange &&
          exchange_checker.has_failed()) begin
        fault.moments += lacks_agreement_since(changed.start_time);
        changed.data[EXCHANGE_SUCCESSFUL] = 1;
      end
      if (fault.kind == RegisterFaultChangesFirstFatal) begin
        fault.moments += first_fatal.is_known(changed.start_time);
        changed.data[FIRST_FATAL_LSB +: FIRST_FATAL_BITS] ^= 1;
      end
      if (fault.kind == RegisterFaultKeepsOldFirstFatal &&
          first_fatal.is_known(changed.start_time) &&
          first_fatal.came_after_clear() &&
          old_log[FIRST_FATAL_LSB +: FIRST_FATAL_BITS] !=
          first_fatal.index()) begin
        fault.moments++;
        changed.data[FIRST_FATAL_LSB +: FIRST_FATAL_BITS] =
            old_log[FIRST_FATAL_LSB +: FIRST_FATAL_BITS];
      end
      if (fault.kind == RegisterFaultKeepsOldReason &&
          timeout_met_clear(RACE_CLOCKS * cfg.clock_period) &&
          shows_timeout(changed.start_time) &&
          old_log[0 +: REASON_BITS] != AdapterTimeoutNone &&
          old_log[0 +: REASON_BITS] !=
          changed.data[0 +: REASON_BITS]) begin
        fault.moments++;
        changed.data[0 +: REASON_BITS] = old_log[0 +: REASON_BITS];
      end
      old_log = changed.data;
      if (fault.kind == RegisterFaultChangesReason) begin
        fault.moments += shows_timeout(changed.start_time);
        changed.data[0 +: $bits(adapter_timeout_e)] = AdapterTimeoutNone;
      end
      if (fault.kind == RegisterFaultNamesSecondStack &&
          changed.data[0 +: $bits(adapter_timeout_e)] inside
              {AdapterTimeoutResponse, AdapterTimeoutActiveEntry}) begin
        fault.moments += shows_timeout(changed.start_time);
        changed.data[LOG_SECOND_STACK] = 1;
      end
    end
  endfunction

  local function void spoil_log(register_bus_item changed, logged_bit_s bits);
    if (fault.kind == RegisterFaultHidesLog && bits.rule == fault.hidden) begin
      fault.moments += bits.story.must_be_set(changed.start_time);
      changed.data[bits.index] = 0;
    end
    if (fault.kind == RegisterFaultShowsReportedErrorsOnly &&
        bits.rule == LinkStatusCorrectableErrorShown && !was_reported) begin
      fault.moments += bits.story.must_be_set(changed.start_time);
      changed.data[bits.index] = 0;
    end
    if (fault.kind == RegisterFaultMasksStatus &&
        bits.register == model.uncorrectable_status &&
        model.uncorrectable_mask.get_mirrored_value() >> bits.index & 1)
      changed.data[bits.index] = 0;
    if (fault.kind == RegisterFaultLogsLongPulseTwice &&
        is_logged_again.exists(bits.rule) && is_logged_again[bits.rule]) begin
      fault.moments += bits.story.must_be_clear();
      changed.data[bits.index] = 1;
    end
    if (fault.kind == RegisterFaultLogsLastingErrorTwice &&
        bits.rule == LinkStatusInternalErrorLogged && link.rdi == StatusLinkError &&
        outlasts_clear.exists(bits.rule) && outlasts_clear[bits.rule]) begin
      fault.moments += bits.story.must_be_clear();
      changed.data[bits.index] = 1;
    end
    if (fault.kind == RegisterFaultLogsOpenWaitTwice && bits.rule == LinkStatusTimeoutLogged &&
        waits_after_clear) begin
      fault.moments += bits.story.must_be_clear();
      changed.data[bits.index] = 1;
    end
    if (fault.kind == RegisterFaultInventsLog) begin
      fault.moments += bits.story.must_be_clear();
      changed.data[bits.index] = 1;
    end
  endfunction
endclass
