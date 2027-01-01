typedef enum int {
  RegisterValueBusAccessAccepted,
  RegisterValueRemoteAccessAccepted,
  RegisterValueProtocolAccessAccepted,
  RegisterValueBusReadMatchesModel,
  RegisterValueRemoteReadMatchesModel,
  RegisterValueProtocolReadMatchesModel,
  RegisterValueBusPartialWriteTakesEffect,
  RegisterValueRemotePartialWriteTakesEffect,
  RegisterValueProtocolPartialWriteTakesEffect,
  RegisterValueBusDefaultsFitCapability,
  RegisterValueRemoteDefaultsFitCapability,
  RegisterValuePhyDefaultsFitCapability,
  RegisterValueCapabilityShowsPart,
  RegisterValuePartHeldFromRemote,
  RegisterValuePartTakenFromProtocol,
  RegisterValuePartHeldInLinkReset,
  RegisterValueStickyHeldInLinkReset,
  RegisterValueDefaultAfterLinkReset,
  RegisterValuePartRestoredByReset,
  RegisterValueCapabilityHeldFromRemote,
  RegisterValueCapabilityTakenFromProtocol,
  RegisterValueFasterSpeedDropped,
  RegisterValueOtherWidthDropped,
  RegisterValueTargetFollowsCapability,
  RegisterValueTargetHeldOnceWritten,
  RegisterValueAbsentRegisterRefused,
  RegisterValueRefusedWriteChangesNothing,
  RegisterValueVoltageSwingSent,
  RegisterValueClockModeSent,
  RegisterValueDataRateSent,
  RegisterValueClockPhaseSent,
  RegisterValueRecalibrationSent,
  RegisterValueHalfWidthSent,
  RegisterValueSingleModuleSent,
  RegisterValueMailboxTriggerStaysClear,
  RegisterValueHoldsSentValue
} register_value_rule_e;

// Predicts the registers from the writes of software, the remote and the
// Protocol Layer, and compares every read. It has a model of its own, so that a
// test can't change what it expects
class register_value_checker extends adapter_checker #(register_value_rule_e);
  localparam int unsigned WORD_BYTES = link_register_model::WORD_BYTES;
  typedef bit [link_register::WORD_BITS-1:0] word_t;
  typedef enum int {UserBus, UserRemote, UserProtocolLayer} user_e;
  typedef enum int {StepBeginWrite, StepEndWrite, StepGiveUpWrite, StepForget,
                StepJudgeRead} step_e;

  uvm_analysis_imp_bus_request #(register_bus_item, register_value_checker)
      bus_request_imp;
  uvm_analysis_imp_bus #(register_bus_item, register_value_checker) bus_imp;
  uvm_analysis_imp_protocol #(sideband_packet, register_value_checker)
      protocol_imp;

  // Mask of the uncorrectable errors before a write to it or to the
  // severity, sent once the write has ended
  uvm_analysis_port #(int unsigned) choice_port;
  design_register_model model;
  virtual phy_fault_if phy_fault_vif;
  virtual phy_parameter_if phy_parameter_vif;

  // Bits whose value is known
  local word_t known[link_register];

  // Write takes effect somewhere between its request and its answer, and a
  // read in that time may return either value
  local int unsigned open_writes[link_register];

  // Fields whose last write left out some of their bytes and that weren't read
  // since, by writer
  local word_t partial[user_e][link_register];

  // Either of two writes at the same time may have been the last
  local bit is_contested[link_register];

  // Value of a register if the last two such writes took effect in the other
  // order. `open_data` and `open_bits` have the write of the remote or the
  // Protocol Layer until its answer is sent
  protected word_t other_order[link_register];
  local word_t last_written[link_register];
  local word_t open_data[link_register];
  local word_t open_bits[link_register];

  // Data that the mailbox has sent of a write without an answer yet
  local word_t sent_value[link_register];

  // Last write to a register by the remote, the Protocol Layer or the mailbox
  local realtime others_wrote_at[link_register];
  local realtime written_at[link_register];

  // Writes of the remote or the Protocol Layer to the data of the mailbox
  local mailbox_data_write_s data_writes[$];

  // Values read since the domain reset, by reader. After a write to Link
  // Control it no longer shows its defaults
  local word_t defaults[user_e][link_register];
  local bit control_was_written;
  local bit in_link_reset;

  // Whether the target of the link was written since the domain reset. It is
  // open after a write that coincided with another one or with a reset
  typedef enum int {TargetStateFollows, TargetStateWritten, TargetStateOpen} target_state_e;
  typedef enum int {TargetSpeed, TargetWidth} target_e;
  protected target_state_e targets[target_e];
  local link_control_s written_target;
  protected bit capability_was_written;

  // Rx Terminated Control shows the bit of the PHY's capability until it is
  // written. Rx Clock Mode Select has a default of 1 if the part has no Strobe
  // Mode. The 1 then stays whatever software writes, which is a choice of this
  // design and not of the spec
  typedef enum int {TerminationStateFollows, TerminationStateWritten,
                TerminationStateOpen} termination_state_e;
  protected termination_state_e termination_state;
  protected bit written_clock_mode;
  local bit clock_mode_known;

  // `was_written` marks registers that were written since the domain reset.
  // `is_learned` marks registers whose build value has been read
  local bit was_written[link_register];
  local bit is_learned[link_register];

  // Last event of a register that only this die writes. The next read of the
  // register has to show its effect
  protected register_value_rule_e next_rule[link_register];

  // Any write of a 1 may start an access, even while another one runs. The
  // first later read of a 0 shows that the access has ended
  typedef enum int {TriggerStateNeverSet, TriggerStateMayBeSet,
                TriggerStateCleared} trigger_state_e;
  protected trigger_state_e trigger_state;

  // Last read of each register over the bus
  local word_t   last_data[link_register];
  local realtime last_read[link_register];

  covergroup part_writes with function sample(user_e writer,
                                              bit [WORD_BYTES-1:0] enables);
    option.per_instance = 1;
    option.comment = "PHC-REG-01, who describes the PHY with which bytes";
    writers: coverpoint writer;
    bytes: coverpoint enables {
      ignore_bins none = {0};
    }
    writers_and_bytes: cross writers, bytes;
  endgroup

  // Bus access is at most one register wide
  covergroup capability_writes with function sample(
      user_e writer, bit is_long, bit [WORD_BYTES-1:0] enables, bit is_faster,
      bit [2:0] width);
    option.per_instance = 1;
    option.comment = "LKC-REG-01, who says what the die can do";
    writers: coverpoint writer;
    lengths: coverpoint is_long;
    speeds: coverpoint enables[0] {
      bins with_the_speed = {1};
      bins without_it     = {0};
    }
    faster: coverpoint is_faster iff (enables[0]);
    writers_and_lengths: cross writers, lengths {
      ignore_bins never = binsof(writers) intersect {UserBus} &&
                          binsof(lengths) intersect {1};
    }
    widths: coverpoint width iff (enables[0]) {
      bins built  = {MAX_X16, MAX_X8};
      bins wider  = {[1:4]};
      bins no_width = {5, 6};
    }
    writers_and_speeds: cross writers, faster;
    writers_and_widths: cross writers, widths;
  endgroup

  covergroup target_reads with function sample(target_e target,
                                               target_state_e state,
                                               bit had_new_capability);
    option.per_instance = 1;
    option.comment = "targets of the link, read before and after a write";
    fields: coverpoint target;
    states: coverpoint state {
      bins judged[] = {TargetStateFollows, TargetStateWritten};
    }
    changed: coverpoint had_new_capability;
    each_way: cross fields, states, changed;
  endgroup

  // Requests without an answer yet, by requester and tag
  local sideband_packet requests[user_e][bit [4:0]];


  `uvm_component_utils(register_value_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_request_imp = new("bus_request_imp", this);
    bus_imp = new("bus_imp", this);
    protocol_imp = new("protocol_imp", this);
    choice_port = new("choice_port", this);
    part_writes = new();
    capability_writes = new();
    target_reads = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    model = create_link_registers("expected_registers");
    if (!uvm_config_db #(virtual phy_fault_if)::get(this, "", "phy_faults",
                                                   phy_fault_vif))
      `uvm_fatal("no_interface", "no phy_fault_if named phy_faults")
    if (!uvm_config_db #(virtual phy_parameter_if)::get(
            this, "", "phy_parameters", phy_parameter_vif))
      `uvm_fatal("no_interface", "no phy_parameter_if named phy_parameters")
  endfunction

  // Register follows its pins and shows them a little later
  virtual task run_phase(uvm_phase phase);
    super.run_phase(phase);
    forever begin
      @(phy_fault_vif.seen);
      void'(model.sideband_faults.predict(phy_fault_vif.seen));
      known[model.sideband_faults] = '1;
      written_at[model.sideband_faults] =
          $realtime + SIDEBAND_FAULT_CLOCKS * cfg.clock_period;
    end
  endtask

  virtual function string rule_name(register_value_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    uvm_reg registers[$];
    if (link.registers_survived) begin
      forget_requests(UserRemote);
      forget_requests(UserProtocolLayer);
      expect_rule(model.part_capability, RegisterValuePartHeldInLinkReset);
      return;
    end
    model.reset();
    defaults.delete();
    targets[TargetSpeed] = TargetStateFollows;
    targets[TargetWidth] = TargetStateFollows;
    capability_was_written = 0;
    control_was_written = 0;
    trigger_state = TriggerStateNeverSet;
    known.delete();
    open_writes.delete();
    is_contested.delete();
    other_order.delete();
    sent_value.delete();
    others_wrote_at.delete();
    data_writes.delete();
    partial.delete();
    written_at.delete();
    was_written.delete();
    last_data.delete();
    requests.delete();
    next_rule.delete();
    model.get_registers(registers);
    foreach (registers[i]) begin
      link_register register;
      if (!$cast(register, registers[i])) continue;
      known[register] = '1;
      if (!is_learned.exists(register))
        known[register] &= ~register.chosen_by_build;
    end
    restore_phy_defaults();
    expect_rule(model.part_capability, RegisterValuePartRestoredByReset);
  endfunction

  // Without a known value there is nothing to compare
  local function void expect_rule(link_register register,
                                  register_value_rule_e rule);
    if ((judged_bits(register) & register.writable()) != 0)
      next_rule[register] = rule;
  endfunction

  // Link reset by software holds every field that isn't sticky at its
  // default. A write that is open as the reset begins or ends may count or not
  virtual function void note_register_event(adapter_register_event item);
    uvm_reg registers[$];
    in_link_reset = item.settings.link_reset;
    if (item.settings.link_reset == item.past_settings.link_reset) return;
    next_rule.delete();
    model.get_registers(registers);
    foreach (registers[i]) begin
      link_register register;
      if ($cast(register, registers[i])) reset_register(register);
    end
    restore_phy_defaults();
    expect_rule(model.part_capability, RegisterValuePartHeldInLinkReset);
    defaults.delete();
    capability_was_written = 0;
    control_was_written = has_open_write(model.link_control) ||
                          has_open_write(model.link_capability);
    targets[TargetSpeed] = TargetStateFollows;
    targets[TargetWidth] = TargetStateFollows;
  endfunction

  local function void restore_phy_defaults();
    termination_state = TerminationStateFollows;
    written_clock_mode = 0;
    clock_mode_known = 1;
    follow_part();
  endfunction

  local function void note_phy_control(word_t data, word_t written);
    if (!written[TERMINATION]) return;
    clock_mode_known = !is_contested.exists(model.phy_control);
    termination_state = clock_mode_known ? TerminationStateWritten
                                         : TerminationStateOpen;
    written_clock_mode = data[CLOCK_MODE_SELECT];
  endfunction

  // Sets both bits of the model to the value of the capability register of the
  // part
  local function void follow_part();
    link_register control = model.phy_control;
    word_t part = model.part_capability.get_mirrored_value();
    word_t part_known = has_open_write(model.part_capability)
        ? 0 : judged_bits(model.part_capability);
    word_t value = control.get_mirrored_value();
    word_t value_known = known.exists(control) ? known[control] : 0;
    if (termination_state != TerminationStateWritten) begin
      value[TERMINATION] = part[TERMINATION];
      value_known[TERMINATION] = part_known[TERMINATION] &&
                                 termination_state == TerminationStateFollows;
    end
    value[CLOCK_MODE_SELECT] = written_clock_mode;
    value_known[CLOCK_MODE_SELECT] = clock_mode_known;
    if (part_known[CLOCK_MODE_LSB +: CLOCK_MODE_BITS] != '1)
      value_known[CLOCK_MODE_SELECT] &= written_clock_mode;
    else if (part[CLOCK_MODE_LSB +: CLOCK_MODE_BITS] != 0) begin
      value[CLOCK_MODE_SELECT] = 1;
      value_known[CLOCK_MODE_SELECT] = 1;
    end
    known[control] = value_known;
    void'(control.predict(value, '1, UVM_PREDICT_DIRECT));
  endfunction

  local function void reset_register(link_register register);
    word_t old_value = register.get_mirrored_value();
    word_t certain = is_learned.exists(register)
        ? '1 : ~register.chosen_by_build;
    if (has_open_write(register)) is_contested[register] = 1;
    other_order.delete(register);
    sent_value.delete(register);
    register.reset_link();
    known[register] = known[register] & register.sticky |
                      certain & ~register.sticky;
    foreach (partial[user]) partial[user][register] &= register.sticky;
    written_at[register] = $realtime;
    if (register.sticky != 0)
      expect_rule(register, RegisterValueStickyHeldInLinkReset);
    else if (((old_value ^ register.get_mirrored_value()) &
              judged_bits(register)) != 0)
      expect_rule(register, RegisterValueDefaultAfterLinkReset);
  endfunction

  local function bit has_open_write(link_register register);
    return open_writes.exists(register) && open_writes[register] != 0;
  endfunction

  virtual function void write_bus_request(register_bus_item item);
    link_register register = model.find(item.address);
    if (register != null && item.is_write) begin_write(register);
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    if (register == null) return;
    `AGENT_CHECK_RULE(RegisterValueBusAccessAccepted, item.is_denied === 0,
                ("expected an answer from %s, actual %s", register.get_name(),
                 item.convert2string()))
    if (item.is_write)
      end_write(register, item.data, item.is_denied === 0 ? item.byte_enable
                                                          : '0,
                UserBus);
    else if (item.is_denied === 0 && is_settled(register, item.start_time))
      judge_bus_read(register, item.data, item.start_time);
  endfunction

  local function void judge_bus_read(link_register register, word_t data,
                                     realtime item_start);
    word_t rest = judge_partial_writes(register, data, '1);
    `AGENT_CHECK_RULE(RegisterValueBusReadMatchesModel, fits(register, data, rest),
                ("expected %s, actual 0x%0h", expectation(register, rest), data))
    learn(register, data, '1);
    note_default(register, data, UserBus);
    if (register == model.link_control) judge_targets(data, item_start);
    if (register == model.mailbox_control)
      judge_trigger(data[MAILBOX_TRIGGER]);
    last_data[register] = data;
    last_read[register] = $realtime;
    if (register inside {model.phy_capability, model.phy_control,
                         model.link_capability, model.link_control})
      judge_phy_settings();
  endfunction

  // "This bit automatically clears when the write or read access triggered by
  // this bit being set, is complete". Software would take a 1 that returns for
  // an access that is still running
  local function void judge_trigger(bit is_set);
    if (trigger_state != TriggerStateMayBeSet)
      `AGENT_CHECK_RULE(RegisterValueMailboxTriggerStaysClear, !is_set,
                  ("expected the trigger at 0 until software sets it, %s",
                   "actual 1"))
    else if (!is_set) trigger_state = TriggerStateCleared;
  endfunction

  // Both reads have to show the same settings. The PHY gets them a few clocks
  // before software can read them
  local function void judge_phy_settings();
    word_t capability;
    word_t control;
    bit takes_strobe;
    if (!is_last_read_valid(model.phy_capability) ||
        !is_last_read_valid(model.phy_control)) return;
    capability = last_data[model.phy_capability];
    control = last_data[model.phy_control];
    takes_strobe = capability[CLOCK_MODE_LSB +: CLOCK_MODE_BITS] == 0;
    if (termination_state == TerminationStateFollows)
      `AGENT_CHECK_RULE(RegisterValuePhyDefaultsFitCapability,
                  control[TERMINATION] == capability[TERMINATION],
                  ("expected the termination of 0x%0h, actual 0x%0h",
                   capability, control))
    if (!takes_strobe || clock_mode_known)
      `AGENT_CHECK_RULE(RegisterValuePhyDefaultsFitCapability,
                  control[CLOCK_MODE_SELECT] ==
                      (!takes_strobe || written_clock_mode),
                  ("expected the clock mode for 0x%0h with 0b%0b written, %s",
                   capability, written_clock_mode,
                   $sformatf("actual 0x%0h", control)))
    judge_setting(RegisterValueVoltageSwingSent, phy_parameter_vif.voltage_swing,
                  capability[VOLTAGE_SWING_LSB +: VOLTAGE_SWING_BITS]);
    judge_setting(RegisterValueClockModeSent, phy_parameter_vif.clock_mode,
                  control[CLOCK_MODE_SELECT] || !takes_strobe);
    judge_data_rate();
    judge_clock_phase(capability[CLOCK_PHASE_LSB +: CLOCK_PHASE_BITS],
                      control[CLOCK_PHASE_SELECT]);
    judge_setting(RegisterValueRecalibrationSent, phy_parameter_vif.recalibration,
                  capability[RECALIBRATION_SUPPORT] &&
                  control[RECALIBRATION_ENABLE]);

    // This die has one module and none of the optional sideband features
    judge_setting(RegisterValueSingleModuleSent,
                  {phy_parameter_vif.has_sideband_features,
                   phy_parameter_vif.module_number}, 0);
    if (is_last_read_valid(model.link_capability))
      judge_setting(RegisterValueHalfWidthSent, phy_parameter_vif.is_half_module,
                    last_data[model.link_capability][HALF_WIDTH_PART] ||
                    control[FORCED_HALF_WIDTH]);
  endfunction

  // PHY must not advertise a rate above the one that software selected
  local function void judge_data_rate();
    link_capability_s built;
    link_control_s wanted;
    if (!is_last_read_valid(model.link_capability) ||
        !is_last_read_valid(model.link_control)) return;
    built = last_data[model.link_capability];
    wanted = last_data[model.link_control];
    judge_setting(RegisterValueDataRateSent, phy_parameter_vif.data_rate,
                  wanted.target_speed < built.max_speed ? wanted.target_speed
                                                        : built.max_speed);
  endfunction

  // The PHY requests the quadrature clock "only" if "the receiver requires" it
  // and the rate in the same message is 24 GT/s or more. The last encoding of
  // the receiver's requirement is reserved
  local function void judge_clock_phase(bit [CLOCK_PHASE_BITS-1:0] phases,
                                        bit is_selected);
    if (phases == '1) return;
    judge_setting(RegisterValueClockPhaseSent, phy_parameter_vif.clock_phase,
                  is_selected && phases != 0 &&
                  phy_parameter_vif.data_rate >= SPEED_24);
  endfunction

  local function bit is_last_read_valid(link_register register);
    return last_data.exists(register) &&
           is_settled(register, last_read[register]);
  endfunction

  protected virtual function void judge_setting(register_value_rule_e rule,
                                                word_t actual, word_t expected);
    `AGENT_CHECK_RULE(rule, phy_parameter_vif.valid === 1 && actual === expected,
                ("expected 0x%0h for the capability 0x%0h and control 0x%0h, %s",
                 expected, last_data[model.phy_capability],
                 last_data[model.phy_control],
                 $sformatf("actual 0x%0h with valid 0b%0b", actual,
                           phy_parameter_vif.valid)))
  endfunction

  local function void note_default(link_register register, word_t data,
                                   user_e reader);
    if (control_was_written || reader == UserProtocolLayer ||
        register != model.link_capability && register != model.link_control)
      return;
    defaults[reader][register] = data;
    if (defaults[reader].size() == 2)
      judge_defaults(defaults[reader][model.link_capability],
                     defaults[reader][model.link_control], reader);
  endfunction

  // "Default is same as" the field of that name in Link Capability, and 0 for
  // the bits that start an action
  local function void judge_defaults(word_t capability, word_t control,
                                     user_e reader);
    `AGENT_CHECK_RULE(reader == UserBus ? RegisterValueBusDefaultsFitCapability
                                 : RegisterValueRemoteDefaultsFitCapability,
                has_link_control_defaults(capability, control),
                ("expected Link Control 0x%0h for a capability of 0x%0h, %s",
                 default_link_control(capability), capability,
                 $sformatf("actual 0x%0h", control)))
  endfunction

  local function void leave_targets_open();
    targets[TargetSpeed] = TargetStateOpen;
    targets[TargetWidth] = TargetStateOpen;
  endfunction

  // "Default is same as" the Max field of the capability, which firmware may
  // still set up. A value that software has written stays, whatever the die
  // supports
  local function void judge_targets(word_t data, realtime since);
    link_control_s control = data;
    link_capability_s capability = model.link_capability.get_mirrored_value();
    link_capability_s is_known = judged_bits(model.link_capability);
    if (!is_settled(model.link_capability, since)) return;
    judge_target(TargetSpeed, control.target_speed, capability.max_speed,
                 written_target.target_speed, is_known.max_speed == '1);
    judge_target(TargetWidth, control.target_width,
                 target_width_of(capability.max_width),
                 written_target.target_width, is_known.max_width == '1);
  endfunction

  local function void judge_target(target_e target, logic [3:0] actual,
                                   logic [3:0] by_default,
                                   logic [3:0] written, bit knows_default);
    string name = target.name();
    if (targets[target] == TargetStateWritten)
      `AGENT_CHECK_RULE(RegisterValueTargetHeldOnceWritten, actual === written,
                  ("expected %s to stay 0x%0h, actual 0x%0h", name, written,
                   actual))
    else if (targets[target] == TargetStateFollows && knows_default)
      `AGENT_CHECK_RULE(RegisterValueTargetFollowsCapability, actual === by_default,
                  ("expected %s to be the default 0x%0h, actual 0x%0h", name,
                   by_default, actual))
    else return;
    target_reads.sample(target, targets[target], capability_was_written);
  endfunction

  // Values that the fields show in a design without an error
  local function word_t known_targets();
    link_control_s shown = written_target;
    link_capability_s capability = model.link_capability.get_mirrored_value();
    if (targets[TargetSpeed] == TargetStateFollows)
      shown.target_speed = capability.max_speed;
    if (targets[TargetWidth] == TargetStateFollows)
      shown.target_width = target_width_of(capability.max_width);
    return shown;
  endfunction

  local function bit knows_speed();
    link_capability_s is_known = judged_bits(model.link_capability);
    return targets[TargetSpeed] == TargetStateWritten ||
           targets[TargetSpeed] == TargetStateFollows &&
           is_known.max_speed == '1 &&
           is_settled(model.link_capability, $realtime);
  endfunction

  // Speed field spans two bytes, and a byte that isn't written keeps its
  // part. The spec doesn't define the effect of a reserved value
  local function void note_target_write(word_t data, word_t written);
    link_control_s taken = written;
    link_control_s merged = known_targets() & ~written | data & written;
    if (taken.target_speed != 0)
      note_target(TargetSpeed, taken.target_speed == '1 || knows_speed(),
                  merged.target_speed <= FASTEST_SPEED);
    if (taken.target_width != 0)
      note_target(TargetWidth, 1, merged.target_width inside {[1:6]});
    written_target = merged;
  endfunction

  local function void note_target(target_e target, bit is_whole,
                                  bit is_defined);
    targets[target] = is_whole && is_defined &&
                      !is_contested.exists(model.link_control)
                          ? TargetStateWritten : TargetStateOpen;
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (is_register_request(packet.opcode) &&
        packet.direction == SidebandDirectionFromRemote && !link.was_lost(packet))
      note_request(packet, UserRemote);
    if (is_completion(packet.opcode) && packet.direction == SidebandDirectionToRemote)
      note_completion(packet, UserRemote);
  endfunction

  // On FDI only the Protocol Layer sends requests, and its requests stay open
  // when a link ends
  virtual function void write_protocol(sideband_packet packet);
    if (is_register_request(packet.opcode))
      note_request(packet, UserProtocolLayer);
    if (is_completion(packet.opcode)) note_completion(packet, UserProtocolLayer);
  endfunction

  local function void note_request(sideband_packet packet, user_e user);
    requests[user][packet.tag] = packet;
    if (!is_register_read(packet.opcode))
      foreach_word(packet, StepBeginWrite, packet.data, user);
  endfunction

  local function void note_completion(sideband_packet packet, user_e user);
    if (packet.is_stall() || !requests.exists(user) ||
        !requests[user].exists(packet.tag)) return;
    judge_answer(requests[user][packet.tag], packet, user);
    requests[user].delete(packet.tag);
  endfunction

  // Lost request may still be served
  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (is_link_down(link.rdi)) forget_requests(UserRemote);
  endfunction

  local function void forget_requests(user_e user);
    if (!requests.exists(user)) return;
    foreach (requests[user][tag])
      if (!is_register_read(requests[user][tag].opcode))
        foreach_word(requests[user][tag], StepForget, 0, user);
    requests.delete(user);
  endfunction

  local function void judge_answer(sideband_packet request,
                                   sideband_packet completion, user_e user);
    bit is_accepted = completion.status == SidebandStatusSuccessfulCompletion;
    if (!request.poison && !request.is_broken_request() &&
        has_all_words(request))
      `AGENT_CHECK_RULE(user == UserRemote ? RegisterValueRemoteAccessAccepted
                                    : RegisterValueProtocolAccessAccepted, is_accepted,
                  ("expected the registers for %s, actual %s",
                   request.convert2string(), completion.convert2string()))
    if (!request.poison && !request.is_broken_request() &&
        writes_absent_register(request))
      `AGENT_CHECK_RULE(RegisterValueAbsentRegisterRefused,
                  completion.status == SidebandStatusUnsupportedRequest,
                  ("expected UR for bytes without a register in %s, actual %s",
                   request.convert2string(), completion.convert2string()))
    if (is_register_read(request.opcode)) begin
      if (is_accepted) foreach_word(request, StepJudgeRead, completion.data, user);
    end else foreach_word(request, is_accepted ? StepEndWrite : StepGiveUpWrite,
                          request.data, user);
  endfunction

  // 64-bit write may include a half without a register
  local function bit has_all_words(sideband_packet request);
    if (model.find(address_of(request, 0)) == null) return 0;
    return !is_64_bit_request(request.opcode) ||
           model.find(address_of(request, 1)) != null ||
           !is_register_read(request.opcode) &&
           address_of(request, 1) == ABSENT_REGISTER &&
           !writes_absent_register(request);
  endfunction

  local function bit writes_absent_register(sideband_packet request);
    return is_64_bit_request(request.opcode) &&
           !is_register_read(request.opcode) &&
           address_of(request, 1) == ABSENT_REGISTER &&
           request.byte_enable[WORD_BYTES +: WORD_BYTES] != 0;
  endfunction

  // 64-bit access covers two registers
  local function void foreach_word(sideband_packet request, step_e step,
                                   bit [sideband_packet_pkg::DATA_BITS-1:0]
                                   data, user_e user);
    int unsigned words = is_64_bit_request(request.opcode) ? 2 : 1;
    for (int unsigned i = 0; i < words; i++) begin
      link_register register = model.find(address_of(request, i));
      word_t word = data[i * link_register::WORD_BITS +:
                         link_register::WORD_BITS];
      bit [WORD_BYTES-1:0] enables = request.byte_enable[i * WORD_BYTES +:
                                                         WORD_BYTES];
      if (register == null) continue;
      if (step == StepEndWrite && register == model.link_capability)
        capability_writes.sample(user, words == 2, enables, is_faster(word),
                                 width_in(word));
      if (is_only_for_this_die(register) && user == UserRemote &&
          step != StepJudgeRead) begin
        if (step == StepEndWrite) note_remote_write(register, enables);
        if (step == StepGiveUpWrite) note_refused_write(register);
        continue;
      end
      case (step)
        StepBeginWrite:   begin
          open_data[register] = word;
          open_bits[register] = bits_of(enables);
          begin_write(register);
          note_data_write(register, word, enables);
        end
        StepEndWrite:    begin
          end_write(register, word, enables, user);
          end_data_write(register, word, enables);
        end
        StepGiveUpWrite: begin
          end_write(register, word, '0, user);
          end_data_write(register, word, enables, 1);
          note_refused_write(register);
        end
        StepForget:        forget(register);
        default:
          if (is_settled(register, request.start_time))
            judge_read(register, word, bits_of(enables), request, user);
      endcase
    end
  endfunction

  // Refused request must not take effect in any part
  local function void note_refused_write(link_register register);
    if (is_only_for_this_die(register))
      expect_rule(register, RegisterValueRefusedWriteChangesNothing);
  endfunction

  // Capabilities of a die can't be changed by the other die
  protected function bit is_only_for_this_die(link_register register);
    return register inside {model.part_capability, model.link_capability};
  endfunction

  // Register ignores a write from the remote, although the answer reports
  // success
  local function void note_remote_write(link_register register,
                                        bit [WORD_BYTES-1:0] enables);
    if (register == model.part_capability) begin
      part_writes.sample(UserRemote, enables);
      expect_rule(register, RegisterValuePartHeldFromRemote);
    end else expect_rule(register, RegisterValueCapabilityHeldFromRemote);
  endfunction

  protected function bit is_faster(word_t data);
    link_capability_s capability = data;
    return capability.max_speed > SPEED_32;
  endfunction

  local function bit [2:0] width_in(word_t data);
    link_capability_s capability = data;
    return capability.max_width;
  endfunction

  // This die has 16 Lanes and can operate with 8
  protected function bit is_other_width(word_t data);
    if (IS_X8_MODULE) return width_in(data) != MAX_X8;
    return !(width_in(data) inside {MAX_X16, MAX_X8});
  endfunction

  // Enabled bytes are "NOT required to be contiguous" over a sideband. Only
  // these bytes change, whatever field they belong to, and the bus has the same
  // rule. Returns the bits that are left to judge
  local function word_t judge_partial_writes(link_register register,
                                             word_t data, word_t asked);
    word_t from_bus = partial_bits(register, asked, UserBus);
    word_t from_remote = partial_bits(register, asked, UserRemote);
    word_t from_protocol = partial_bits(register, asked, UserProtocolLayer);
    if (from_bus != 0)
      `AGENT_CHECK_RULE(RegisterValueBusPartialWriteTakesEffect,
                  fits(register, data, from_bus),
                  ("expected %s, actual 0x%0h", expectation(register, from_bus),
                   data))
    if (from_remote != 0)
      `AGENT_CHECK_RULE(RegisterValueRemotePartialWriteTakesEffect,
                  fits(register, data, from_remote),
                  ("expected %s, actual 0x%0h",
                   expectation(register, from_remote), data))
    if (from_protocol != 0)
      `AGENT_CHECK_RULE(RegisterValueProtocolPartialWriteTakesEffect,
                  fits(register, data, from_protocol),
                  ("expected %s, actual 0x%0h",
                   expectation(register, from_protocol), data))
    asked &= ~from_bus & ~from_remote & ~from_protocol;
    if (next_rule.exists(register)) begin
      `AGENT_CHECK_RULE(next_rule[register], fits(register, data, asked),
                  ("expected %s, actual 0x%0h", expectation(register, asked),
                   data))
      next_rule.delete(register);
      return 0;
    end
    return asked;
  endfunction

  // PHY's capability has no value of its own in the bits of the part. If
  // the two are read one after the other, both have to show the same value
  local function void judge_capability(link_register register, word_t data,
                                       word_t asked);
    link_register other;
    word_t bits;
    if (register == model.phy_capability) other = model.part_capability;
    if (register == model.part_capability) other = model.phy_capability;
    if (other == null) return;
    bits = judged_bits(other) & asked & PART_CAPABILITY_BITS;
    if (bits != 0)
      `AGENT_CHECK_RULE(RegisterValueCapabilityShowsPart, fits(other, data, bits),
                  ("expected %s in %s, actual 0x%0h", expectation(other, bits),
                   register.get_name(), data))
  endfunction

  local function word_t partial_bits(link_register register, word_t asked,
                                     user_e writer);
    if (!partial.exists(writer) || !partial[writer].exists(register)) return 0;
    return judged_bits(register) & asked & partial[writer][register];
  endfunction

  // Contents of bytes that weren't requested are left open
  local function void judge_read(link_register register, word_t data,
                                 word_t asked, sideband_packet request,
                                 user_e reader);
    word_t rest = judge_partial_writes(register, data, asked);
    `AGENT_CHECK_RULE(reader == UserRemote ? RegisterValueRemoteReadMatchesModel
                                    : RegisterValueProtocolReadMatchesModel,
                fits(register, data, rest),
                ("expected %s for %s, actual 0x%0h",
                 expectation(register, rest), request.convert2string(), data))
    learn(register, data, asked);
    if (asked == '1) note_default(register, data, reader);
    if (asked == '1 && register == model.link_control)
      judge_targets(data, request.start_time);
  endfunction

  // Sideband reaches the capability with a configuration access, and the
  // blocks by the number of their locator. Any other access gets an address
  // without a register
  protected function bit [ADDRESS_BITS-1:0] address_of(sideband_packet request,
                                                       int unsigned word);
    return bus_address_of(model, request, word);
  endfunction

  // Read-only register keeps its value whatever is written
  local function void begin_write(link_register register);
    if (register.is_read_only()) return;
    if (register inside {model.link_control, model.link_capability})
      control_was_written = 1;
    next_rule.delete(register);
    was_written[register] = 1;
    if (register == model.part_capability) forget_shown_part();
    open_writes[register]++;
    sent_value.delete(register);
    if (open_writes[register] > 1) is_contested[register] = 1;
    if (register == model.part_capability) follow_part();
  endfunction

  local function void forget_shown_part();
    if (known.exists(model.phy_capability))
      known[model.phy_capability] &= ~PART_CAPABILITY_BITS;
  endfunction

  local function void end_write(link_register register, word_t data,
                                bit [WORD_BYTES-1:0] byte_enable,
                                user_e writer);
    word_t in_part = register.partly_written(byte_enable);
    word_t written = bits_of(byte_enable);
    word_t old_mask = model.uncorrectable_mask.get_mirrored_value();
    word_t old_value = register.get_mirrored_value();
    if (register.is_read_only()) return;
    if (register == model.mailbox_control && data[MAILBOX_TRIGGER] &&
        byte_enable[0]) trigger_state = TriggerStateMayBeSet;
    if (in_link_reset) begin
      written &= register.sticky;
      in_part &= register.sticky;
    end
    if (register == model.part_capability)
      part_writes.sample(writer, byte_enable);
    if (register == model.link_capability) begin
      if (writer == UserBus)
        capability_writes.sample(writer, 0, byte_enable, is_faster(data),
                                 width_in(data));
      written = capability_bits_taken(data, written);
    end
    if (open_writes[register] != 0) open_writes[register]--;
    written_at[register] = $realtime;
    register.follow_write(data, written);
    note_other_order(register, old_value, written);
    known[register] |= written & ~(register.chosen_by_build &
                                   ~register.writable());
    foreach (partial[user]) partial[user][register] &= ~(written | in_part);
    partial[writer][register] |= in_part;
    if (register == model.link_control && !in_link_reset)
      note_target_write(data, written);
    if (register == model.link_capability && written != 0)
      capability_was_written = 1;
    if (register == model.phy_control && !in_link_reset)
      note_phy_control(data, written);
    if (is_contested.exists(register)) known.delete(register);
    if (open_writes[register] == 0) is_contested.delete(register);
    if (writer != UserBus) others_wrote_at[register] = $realtime;
    if (sent_value.exists(register))
      hold_sent_value(register, sent_value[register]);
    if (register inside {model.phy_control, model.part_capability})
      follow_part();
    if (writer == UserProtocolLayer && register == model.part_capability)
      expect_rule(register, RegisterValuePartTakenFromProtocol);
    if (register == model.link_capability)
      expect_capability(data, byte_enable, writer);
    if (register inside {model.uncorrectable_mask,
                         model.uncorrectable_severity})
      choice_port.write(old_mask);
  endfunction

  // Rate or a width that this controller doesn't support leaves the field
  // unchanged. A reserved width isn't supported either
  local function word_t capability_bits_taken(word_t data, word_t written);
    link_capability_s taken = written;
    if (is_faster(data)) taken.max_speed = 0;
    if (is_other_width(data)) taken.max_width = 0;
    return taken;
  endfunction

  local function void expect_capability(word_t data,
                                        bit [WORD_BYTES-1:0] byte_enable,
                                        user_e writer);
    if (byte_enable[0] && is_faster(data))
      expect_rule(model.link_capability, RegisterValueFasterSpeedDropped);
    else if (byte_enable[0] && is_other_width(data))
      expect_rule(model.link_capability, RegisterValueOtherWidthDropped);
    else if (writer == UserProtocolLayer && byte_enable != 0)
      expect_rule(model.link_capability, RegisterValueCapabilityTakenFromProtocol);
  endfunction

  protected function word_t bits_of(bit [WORD_BYTES-1:0] byte_enable);
    foreach (byte_enable[i])
      bits_of[i * link_register::BYTE_BITS +: link_register::BYTE_BITS] =
          {link_register::BYTE_BITS{byte_enable[i]}};
  endfunction

  local function void note_other_order(link_register register,
                                       word_t old_value, word_t written);
    other_order.delete(register);
    if (is_contested.exists(register) && last_written.exists(register))
      other_order[register] =
          register.get_mirrored_value() & ~last_written[register] |
          old_value & last_written[register];
    last_written[register] = written;
  endfunction

  // Returns the other value that a register may hold now, or the known one if
  // there is no other
  function word_t get_other_value(link_register register);
    word_t value = register.get_mirrored_value();
    if (has_open_write(register) && open_bits.exists(register))
      return value & ~open_bits[register] |
             open_data[register] & open_bits[register];
    return other_order.exists(register) ? other_order[register] : value;
  endfunction

  // Request of the mailbox shows the value, so the register held it. Reads
  // since the two writes and the next read have to agree with it. A write that
  // ends later and doesn't show in the request may have been the last one
  virtual function void settle(link_register register, word_t value,
                               realtime since);
    bit is_known_one = value == register.get_mirrored_value();
    if (has_open_write(register)) begin
      if (!is_known_one && open_writes[register] == 1)
        sent_value[register] = value;
      return;
    end
    if (written_at[register] > since && !is_known_one) return;
    if (judged_bits(register) != 0)
      `AGENT_CHECK_RULE(RegisterValueHoldsSentValue, fits(register, value, '1),
                  ("expected %s, actual 0x%0h in the request",
                   expectation(register, '1), value))
    hold_sent_value(register, value);
  endfunction

  local function void hold_sent_value(link_register register, word_t value);
    void'(register.predict(value));
    known[register] = '1;
    foreach (partial[user]) partial[user].delete(register);
    other_order.delete(register);
    sent_value.delete(register);
    expect_rule(register, RegisterValueHoldsSentValue);
  endfunction

  function bit is_written_by_others(link_register register, realtime since);
    return has_open_write(register) ||
           others_wrote_at.exists(register) &&
           others_wrote_at[register] > since;
  endfunction

  local function void note_data_write(link_register register, word_t data,
                                      bit [WORD_BYTES-1:0] byte_enable);
    mailbox_data_write_s write;
    if (!(register inside {model.mailbox_data_low, model.mailbox_data_high}))
      return;
    write.is_high = register == model.mailbox_data_high;
    write.byte_enable = byte_enable;
    write.data = data;
    write.started_at = $realtime;
    write.ended_at = adapter_env_config::NEVER;
    data_writes.push_back(write);
  endfunction

  // Oldest of two equal writes ends first. A refused one changes nothing
  local function void end_data_write(link_register register, word_t data,
                                     bit [WORD_BYTES-1:0] byte_enable,
                                     bit is_refused = 0);
    foreach (data_writes[i])
      if (data_writes[i].is_high == (register == model.mailbox_data_high) &&
          data_writes[i].byte_enable == byte_enable &&
          data_writes[i].data == data &&
          data_writes[i].ended_at == adapter_env_config::NEVER &&
          register inside {model.mailbox_data_low, model.mailbox_data_high})
      begin
        data_writes[i].ended_at = $realtime;
        if (is_refused) data_writes.delete(i);
        return;
      end
  endfunction

  // Writes that were still open at `since` or started later, oldest first
  function void get_data_writes(realtime since,
                                ref mailbox_data_write_s writes[$]);
    data_writes = data_writes.find(item) with (item.ended_at > since);
    writes = data_writes;
  endfunction

  local function void forget(link_register register);
    if (register.is_read_only()) return;
    other_order.delete(register);
    sent_value.delete(register);
    others_wrote_at[register] = $realtime;
    known.delete(register);
    if (register == model.link_control) leave_targets_open();
    foreach (partial[user]) partial[user].delete(register);
    open_writes.delete(register);
    written_at[register] = $realtime;
    if (register == model.phy_control) begin
      termination_state = TerminationStateOpen;
      clock_mode_known = 0;
    end
    if (register inside {model.phy_control, model.part_capability})
      follow_part();
  endfunction

  // Not written since that moment, and the value is known
  function bit is_steady(link_register register, realtime since);
    return is_settled(register, since) &&
           (register.judged & ~judged_bits(register)) == 0;
  endfunction

  local function bit is_settled(link_register register, realtime since);
    if (register inside {model.phy_capability, model.phy_control} &&
        !is_settled(model.part_capability, since)) return 0;
    if (open_writes.exists(register) && open_writes[register] != 0) return 0;
    return !written_at.exists(register) || written_at[register] <= since;
  endfunction

  local function word_t judged_bits(link_register register);
    word_t judged = register.judged | register.chosen_by_build;
    return known.exists(register) ? judged & known[register] : 0;
  endfunction

  local function bit fits(link_register register, word_t data, word_t asked);
    word_t expected = register.get_mirrored_value();
    return ((data ^ expected) & judged_bits(register) & asked) == 0;
  endfunction

  local function string expectation(link_register register, word_t asked);
    return $sformatf("%s 0x%0h in the bits 0x%0h", register.get_name(),
                     register.get_mirrored_value(),
                     judged_bits(register) & asked);
  endfunction

  // Capability shows the choice of the build only while the capability
  // register of the part does
  local function void learn_choice(link_register register, word_t data,
                                   word_t asked);
    if (register.chosen_by_build == 0 || asked != '1 ||
        is_learned.exists(register) || was_written.exists(register)) return;
    if (register == model.phy_capability &&
        was_written.exists(model.part_capability)) return;
    register.learn_choice(data);
    is_learned[register] = 1;
  endfunction

  local function void learn(link_register register, word_t data, word_t asked);
    word_t others = register.get_mirrored_value() & ~asked;
    judge_capability(register, data, asked);
    learn_choice(register, data, asked);
    void'(register.predict(data & asked | others, '1, UVM_PREDICT_READ));
    known[register] |= asked;
    if (asked == '1) other_order.delete(register);
    else if (other_order.exists(register))
      other_order[register] = other_order[register] & ~asked | data & asked;
    foreach (partial[user]) partial[user][register] &= ~asked;
    if (register == model.part_capability) follow_part();
  endfunction
endclass
