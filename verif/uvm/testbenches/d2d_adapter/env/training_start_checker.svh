typedef enum int {
  TrainingStartShownUntilTrained,
  TrainingStartSentUntilTrained,
  TrainingStartIgnoredInTraining,
  TrainingStartOverAfterTraining,
  TrainingStartOverAfterError,
  TrainingStartNotSentWithoutCause,
  TrainingStartReachesProtocol,
  TrainingStartRetrainReachesProtocol
} training_start_rule_e;

// State of the link as software requested a training
typedef enum int {
  TrainingStartInReset,
  TrainingStartInTraining,
  TrainingStartOnActiveLink,
  TrainingStartInRetrain,
  TrainingStartBetweenStates
} training_start_e;

typedef enum int {
  TrainingEndActive,
  TrainingEndError
} training_end_e;

// Checks the software bit that starts the training. It "is automatically
// cleared when Link training completes with either success or error", and a
// write is ignored "if Link Status is 0b and the link is already in training".
// On a link that is up the bit stays set for the full training after Link Down
class training_start_checker extends adapter_checker #(training_start_rule_e);
  // Spec has no time for any of these, so this limit is ours
  localparam int unsigned START_CLOCKS = 8;

  uvm_analysis_imp_bus #(register_bus_item, training_start_checker) bus_imp;
  uvm_analysis_imp_protocol #(sideband_packet, training_start_checker)
      protocol_imp;
  link_register_model model;
  virtual training_state_if training_state_vif;

  typedef enum int {ExpectationAny, ExpectationClear, ExpectationSet, ExpectationIgnored,
                    ExpectationOver, ExpectationFailed} expectation_e;
  protected expectation_e expected;
  local realtime changed_at;
  local realtime state_since;
  local training_start_e origin;

  // Start on a link that is up first waits until the link is down
  local bit has_begun;

  // Link reset by software, and the time at which it ended
  local bit is_held;
  local realtime let_go_at = -1s;

  // Trainings that ended a start whose state was unknown
  local int unsigned unknown_starts_over;

  covergroup starts with function sample(training_start_e origin);
    option.per_instance = 1;
    option.comment = "Start UCIe Link Training, where the link was";
    where: coverpoint origin;
  endgroup

  covergroup ends with function sample(training_start_e origin,
                                       training_end_e result);
    option.per_instance = 1;
    option.comment = "Start UCIe Link Training, how the training ended";
    where: coverpoint origin {
      ignore_bins no_start = {TrainingStartInTraining, TrainingStartBetweenStates};
    }
    how: coverpoint result;
    both: cross where, how;
  endgroup

  covergroup wishes with function sample(bit active, bit retrain);
    option.per_instance = 1;
    option.comment = "requests of software to the Protocol Layer";
    wants_active: coverpoint active;
    wants_retrain: coverpoint retrain;
  endgroup

  `uvm_component_utils(training_start_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    protocol_imp = new("protocol_imp", this);
    starts = new();
    ends = new();
    wishes = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual training_state_if)::get(
            this, "", "training_states", training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
  endfunction

  virtual function string rule_name(training_start_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    if (!link.registers_survived) change(ExpectationClear);
    else outlast_reset();
    state_since = $realtime;
  endfunction

  // "Bit is automatically cleared when Link training completes with either
  // success or error". A training that a reset ended did neither, so its bit
  // stays set for the next one. A bit that was 0 has no reason to rise
  local function void outlast_reset();
    if (changed_at + adapter_env_config::RESET_RACE_CLOCKS * cfg.clock_period >
        link.reset_began) change(ExpectationAny);
    has_begun = 0;
  endfunction

  // Bit isn't sticky, so the link reset by software holds it at 0
  virtual function void note_register_event(adapter_register_event item);
    is_held = item.settings.link_reset;
    if (is_held == item.past_settings.link_reset) return;
    if (!is_held) let_go_at = $realtime;

    // Write over a sideband may arrive after the end of the reset
    if (is_held || expected != ExpectationAny) change(ExpectationClear);
  endfunction

  // Remote and the Protocol Layer may write the register as well
  virtual function void note_message(sideband_packet packet);
    note_other_write(packet);
  endfunction

  virtual function void write_protocol(sideband_packet packet);
    note_other_write(packet);
  endfunction

  local function void note_other_write(sideband_packet packet);
    if (is_register_request(packet.opcode) &&
        !is_register_read(packet.opcode)) change(ExpectationAny);
  endfunction

  local function void change(expectation_e next);
    expected = next;
    changed_at = $realtime;
    has_begun = 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (unknown_starts_over != 0)
      `uvm_info("unknown_start_over", $sformatf("%0d times",
                                                unknown_starts_over), UVM_LOW)
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      follow_training();
      follow_errors();
    join
  endtask

  local task follow_training();
    forever begin
      @(training_state_vif.state);
      state_since = $realtime;
      if (expected == ExpectationAny) follow_unknown_start();
      if (expected != ExpectationSet) continue;
      if (training_state_vif.state == MainStateSbInit) has_begun = 1;
      if (training_state_vif.state == MainStateActive && has_begun) begin
        ends.sample(origin, TrainingEndActive);
        change(ExpectationOver);
      end
    end
  endtask

  // "Bit is automatically cleared when Link training completes with either
  // success or error", whichever agent set it. So its value is known again
  // after one full training, even if it never reads as 0
  local function void follow_unknown_start();
    if (training_state_vif.state == MainStateSbInit && is_settled()) has_begun = 1;
    if (training_state_vif.state != MainStateActive || !has_begun) return;
    unknown_starts_over++;
    change(ExpectationOver);
  endfunction

  // PHY may try more than once, and only gives up with a fatal error
  local task follow_errors();
    forever begin
      @(posedge training_state_vif.training_is_fatal);
      if (expected != ExpectationSet || !has_begun) continue;
      ends.sample(origin, TrainingEndError);
      change(ExpectationFailed);
    end
  endtask

  virtual function void write_bus(register_bus_item item);
    if (model.find(item.address) != model.link_control || item.is_denied !== 0)
      return;
    if (item.is_write) begin
      if (item.byte_enable[START_TRAINING / link_register::BYTE_BITS] &&
          !is_lost(item)) note_write(item.data[START_TRAINING]);
    end else begin
      judge(item, training_state_vif.start_request);
      if (item.start_time > training_state_vif.wants_changed_at +
                            START_CLOCKS * cfg.clock_period)
        judge_wants(item.data, training_state_vif.wants_active, training_state_vif.wants_retrain);
    end
  endfunction

  // Write is lost during the link reset, and its effect is open around the
  // end of the reset
  local function bit is_lost(register_bus_item item);
    if (is_held) return 1;
    if (item.start_time > let_go_at + 2 * cfg.clock_period) return 0;
    change(ExpectationAny);
    return 1;
  endfunction

  // Both bits need the Protocol Layer, which requests the corresponding state
  // on FDI
  protected virtual function void judge_wants(
      bit [link_register::WORD_BITS-1:0] data, logic active, logic retrain);
    wishes.sample(data[START_TRAINING], data[RETRAIN_LINK]);
    `AGENT_CHECK_RULE(TrainingStartReachesProtocol, active === data[START_TRAINING],
                ("expected Active wanted 0b%0b, actual 0b%0b", data[START_TRAINING],
                 active))
    `AGENT_CHECK_RULE(TrainingStartRetrainReachesProtocol, retrain === data[RETRAIN_LINK],
                ("expected Retrain wanted 0b%0b, actual 0b%0b", data[RETRAIN_LINK],
                 retrain))
  endfunction

  // Write of a 1 to a bit that is already set is no transition, and the
  // effect of a write of a 0 is a choice of the implementation
  local function void note_write(bit value);
    if (!value &&
        expected inside {ExpectationClear, ExpectationIgnored, ExpectationOver,
                         ExpectationFailed}) return;
    if (value && expected == ExpectationSet) return;
    if (!value || expected == ExpectationAny || !is_settled()) begin
      change(ExpectationAny);
      return;
    end
    origin = where_link_is();
    starts.sample(origin);
    case (origin)
      TrainingStartBetweenStates: change(ExpectationAny);
      TrainingStartInTraining:    change(ExpectationIgnored);
      default:                    change(ExpectationSet);
    endcase
  endfunction

  local function training_start_e where_link_is();
    if ($realtime - state_since < START_CLOCKS * cfg.clock_period)
      return TrainingStartBetweenStates;
    case (training_state_vif.state)
      MainStateReset:   return is_link_down(link.rdi) ? TrainingStartInReset
                                                 : TrainingStartBetweenStates;
      MainStateSbInit, MainStateMbInit, MainStateMbTrain:
        return is_link_down(link.rdi) ? TrainingStartInTraining : TrainingStartInRetrain;
      MainStateActive:  return is_active(link.fdi) ? TrainingStartOnActiveLink
                                              : TrainingStartBetweenStates;
      MainStatePhyRetrain: return TrainingStartInRetrain;
      default:             return TrainingStartBetweenStates;
    endcase
  endfunction

  local function bit is_settled();
    return $realtime - changed_at > START_CLOCKS * cfg.clock_period;
  endfunction

  protected virtual function void judge(register_bus_item item, logic pin);
    bit shown = item.data[START_TRAINING];
    if (!is_settled() ||
        item.start_time < changed_at + START_CLOCKS * cfg.clock_period) return;
    if (expected == ExpectationAny) begin
      // Software has read the bit, so its value is known from here on
      if (!shown) change(ExpectationClear);
      return;
    end
    if (expected == ExpectationSet) begin
      `AGENT_CHECK_RULE(TrainingStartShownUntilTrained, shown,
                  ("expected 1 until the training ends, actual 0x%0h, %s",
                   item.data, origin.name()))
      `AGENT_CHECK_RULE(TrainingStartSentUntilTrained, pin === 1,
                  ("expected a training request to the PHY, actual 0b%0b, %s", pin,
                   origin.name()))
      return;
    end
    `AGENT_CHECK_RULE(TrainingStartNotSentWithoutCause, pin === 0,
                ("expected no training request to the PHY, actual 0b%0b", pin))
    case (expected)
      ExpectationIgnored:
        `AGENT_CHECK_RULE(TrainingStartIgnoredInTraining, !shown,
                    ("expected 0 for a start in a training, actual 0x%0h",
                     item.data))
      ExpectationOver:
        `AGENT_CHECK_RULE(TrainingStartOverAfterTraining, !shown,
                    ("expected 0 after the training, actual 0x%0h", item.data))
      ExpectationFailed:
        `AGENT_CHECK_RULE(TrainingStartOverAfterError, !shown,
                    ("expected 0 after the training failed, actual 0x%0h",
                     item.data))
      default: ;
    endcase
  endfunction
endclass
