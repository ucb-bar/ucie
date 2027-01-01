// Checker of register values with a planted fault. It receives register
// accesses with one error, as if the design had made it
class faulty_value_checker extends register_value_checker;
  local register_fault fault;

  // Requests without an answer, of the side that the fault applies to
  local sideband_packet open[bit [4:0]];

  // Writes whose value shows up wrongly in a register that only this die may
  // write
  local sideband_packet writes_open[bit [4:0]];
  local word_t          shown;
  local bit             shows_wrong;

  // Value of the write that the mailbox didn't send, where two writes coincided
  local word_t unsent_value[link_register];

  // Value of a register that a write over the bus should not have changed
  local word_t kept[link_register];

  `uvm_component_utils(faulty_value_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    if (fault.kind == RegisterFaultDeniesBusAccess) begin
      changed.is_denied = 1;
      fault.moments += register != null;
    end
    if (fault.kind == RegisterFaultChangesBusValue && !item.is_write) begin
      changed.data = ~item.data;
      fault.moments += register != null && register.judged != 0;
    end
    if (fault.kind == RegisterFaultLowersDefaultSpeed && !item.is_write &&
        register == model.link_control) lower_speed(changed);
    if (!item.is_write && register == model.link_control &&
        capability_was_written) change_target(changed);
    if (fault.kind == RegisterFaultKeepsPartOfField && register != null)
      keep_part(register, item, changed);
    if (register != null && register == victim()) change_victim(changed);
    if (fault.kind == RegisterFaultSetsTriggerAgain && !item.is_write &&
        register == model.mailbox_control &&
        trigger_state == TriggerStateCleared) begin
      changed.data[MAILBOX_TRIGGER] = 1;
      fault.moments++;
    end
    if (fault.kind == RegisterFaultHidesPart && !item.is_write &&
        register == model.phy_capability) begin
      changed.data = item.data ^ 1 << VOLTAGE_SWING_LSB;
      fault.moments++;
    end
    if (fault.kind == RegisterFaultChangesPhyDefaults && !item.is_write &&
        register == model.phy_control) begin
      changed.data = item.data ^ 1 << TERMINATION;
      fault.moments++;
    end
    if (fault.kind == RegisterFaultKeepsPhyDefaults && !item.is_write &&
        register == model.phy_control) begin
      if (termination_state == TerminationStateFollows)
        changed.data[TERMINATION] = RATES_TERMINATED != 0;
      changed.data[CLOCK_MODE_SELECT] = written_clock_mode;
      fault.moments += changed.data != item.data;
    end
    if (!item.is_write && register != null && next_rule.exists(register)) begin
      if (fault.kind == RegisterFaultShowsOtherWrite &&
          next_rule[register] == RegisterValueHoldsSentValue)
        flip(changed, item.data ^ unsent_value[register]);

      // Link Control has rules of its own
      if (fault.kind == RegisterFaultLinkResetKeepsValue &&
          register != model.link_control &&
          next_rule[register] == RegisterValueDefaultAfterLinkReset)
        flip(changed, register.writable() & ~register.sticky);
      if (fault.kind == RegisterFaultLinkResetClearsSticky &&
          next_rule[register] == RegisterValueStickyHeldInLinkReset)
        flip(changed, register.writable() & register.sticky);
    end
    super.write_bus(changed);
  endfunction

  virtual function void settle(link_register register, word_t value,
                               realtime since);
    word_t known_one = register.get_mirrored_value();
    unsent_value[register] = value == known_one ? get_other_value(register)
                                                : known_one;
    super.settle(register, value, since);
  endfunction

  local function void flip(register_bus_item changed, word_t bits);
    changed.data ^= bits;
    fault.moments += bits != 0;
  endfunction

  // Changes the next read after the event that the fault applies to
  local function void change_victim(register_bus_item changed);
    link_register register = victim();
    register_value_rule_e broken = fault.kind == RegisterFaultResetKeepsPart
        ? RegisterValuePartRestoredByReset : RegisterValuePartHeldInLinkReset;
    if (changed.is_write) begin
      shows_wrong = 0;
      if (fault.kind == RegisterFaultTakesFasterSpeed && changed.byte_enable[0] &&
          is_faster(changed.data)) show_field(changed.data);
      if (fault.kind == RegisterFaultTakesOtherWidth && changed.byte_enable[0] &&
          !is_faster(changed.data) && is_other_width(changed.data))
        show_field(changed.data);
      return;
    end
    if (shows_wrong) begin
      fault.moments += changed.data != shown;
      changed.data = shown;
    end
    if (!(fault.kind inside {RegisterFaultResetKeepsPart, RegisterFaultLinkResetChangesPart}) ||
        !next_rule.exists(register) || next_rule[register] != broken) return;
    changed.data ^= PART_CAPABILITY_BITS;
    fault.moments++;
  endfunction

  // Model has the rest of the write a moment later
  local function void show_field(word_t data);
    link_capability_s taken = data;
    fork begin
      link_capability_s model_value;
      #0;
      model_value = model.link_capability.get_mirrored_value();
      if (fault.kind == RegisterFaultTakesOtherWidth)
        model_value.max_width = taken.max_width;
      else model_value.max_speed = taken.max_speed;
      shown = model_value;
      shows_wrong = 1;
    end join_none
  endfunction

  // Register that the fault applies to, if it is one of these
  local function link_register victim();
    if (fault.kind inside {RegisterFaultTakesRemoteCapability,
                           RegisterFaultLeavesProtocolCapability,
                           RegisterFaultTakesFasterSpeed, RegisterFaultTakesOtherWidth})
      return model.link_capability;
    if (fault.kind inside {RegisterFaultTakesRemotePart, RegisterFaultLeavesProtocolPart,
                           RegisterFaultLinkResetChangesPart, RegisterFaultResetKeepsPart,
                           RegisterFaultTakesRefusedWrite})
      return model.part_capability;
    return null;
  endfunction

  protected virtual function void judge_setting(register_value_rule_e rule,
                                                word_t actual, word_t expected);
    register_fault_e culprit;
    case (rule)
      RegisterValueVoltageSwingSent: culprit = RegisterFaultChangesVoltageSwing;
      RegisterValueClockModeSent:    culprit = RegisterFaultChangesClockMode;
      RegisterValueDataRateSent:     culprit = RegisterFaultChangesDataRate;
      RegisterValueClockPhaseSent:   culprit = RegisterFaultChangesClockPhase;
      RegisterValueHalfWidthSent:    culprit = RegisterFaultChangesHalfWidth;
      RegisterValueSingleModuleSent: culprit = RegisterFaultSendsOtherModule;
      default:                       culprit = RegisterFaultChangesRecalibration;
    endcase
    fault.moments += fault.kind == culprit;
    super.judge_setting(rule, actual, expected);
  endfunction

  // Faults on the pins to the PHY
  virtual task run_phase(uvm_phase phase);
    case (fault.kind)
      RegisterFaultChangesVoltageSwing:  phy_parameter_vif.flip.voltage_swing = 1;
      RegisterFaultChangesClockMode:     phy_parameter_vif.flip.clock_mode = 1;
      RegisterFaultChangesDataRate:      phy_parameter_vif.flip.data_rate = 1;
      RegisterFaultChangesClockPhase:    phy_parameter_vif.flip.clock_phase = 1;
      RegisterFaultChangesHalfWidth:     phy_parameter_vif.flip.is_half_module = 1;
      RegisterFaultSendsOtherModule:     phy_parameter_vif.flip.module_number = 1;
      RegisterFaultChangesRecalibration: phy_parameter_vif.flip.recalibration = 1;
      default:                           ;
    endcase
    super.run_phase(phase);
  endtask

  local function void lower_speed(register_bus_item changed);
    link_control_s control = changed.data;
    control.target_speed--;
    changed.data = control;
    fault.moments++;
  endfunction

  local function void change_target(register_bus_item changed);
    link_control_s control = changed.data;
    target_state_e state = fault.kind == RegisterFaultFreezesTarget ? TargetStateFollows
                                                        : TargetStateWritten;
    if (!(fault.kind inside {RegisterFaultFreezesTarget, RegisterFaultChangesWrittenTarget}) ||
        targets[TargetSpeed] != state) return;
    control.target_speed ^= 1;
    changed.data = control;
    fault.moments++;
  endfunction

  local function void keep_part(link_register register, register_bus_item item,
                                register_bus_item changed);
    if (item.is_write) begin
      kept[register] = register.partly_written(item.byte_enable);
      return;
    end
    if (!kept.exists(register)) return;
    changed.data = item.data ^ kept[register];
    fault.moments += (kept[register] & register.judged) != 0;
    kept.delete(register);
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (fault.kind inside {RegisterFaultTakesRemotePart, RegisterFaultTakesRemoteCapability}) begin
      super.note_message(packet);
      mix_up(packet);
    end else if (fault.kind == RegisterFaultChangesDefaultFormat)
      super.note_message(change_format(packet));
    else super.note_message(spoil(packet, RegisterFaultRefusesRemoteAccess,
                                  RegisterFaultChangesRemoteValue, RegisterFaultLosesRemoteBytes));
  endfunction

  local function sideband_packet change_format(sideband_packet packet);
    sideband_packet changed;
    link_control_s control;
    if (is_register_read(packet.opcode)) open[packet.tag] = packet;
    if (!is_completion(packet.opcode) || !open.exists(packet.tag) ||
        packet.is_stall() || is_64_bit_request(open[packet.tag].opcode) ||
        model.find(address_of(open[packet.tag], 0)) != model.link_control)
      return packet;
    if (!$cast(changed, packet.clone())) `uvm_fatal("clone", "not a packet")
    control = changed.data;
    control.flit_68b = !control.flit_68b;
    changed.data = control;
    fault.moments++;
    return changed;
  endfunction

  // Register accepts a write that it should ignore, or ignores one that it
  // should accept
  local function void mix_up(sideband_packet packet);
    link_register register = victim();
    sideband_packet request;
    int unsigned word;
    word_t enabled;
    word_t data;
    if (is_register_request(packet.opcode) &&
        !is_register_read(packet.opcode) && finds_victim(packet, word))
      writes_open[packet.tag] = packet;
    if (!is_completion(packet.opcode) || packet.is_stall() ||
        !writes_open.exists(packet.tag)) return;
    request = writes_open[packet.tag];
    writes_open.delete(packet.tag);
    void'(finds_victim(request, word));
    if (packet.status != SidebandStatusSuccessfulCompletion ^
        fault.kind == RegisterFaultTakesRefusedWrite) return;
    shows_wrong = 1;
    if (!(fault.kind inside {RegisterFaultTakesRemotePart, RegisterFaultTakesRemoteCapability,
                             RegisterFaultTakesRefusedWrite})) return;
    enabled = bits_of(request.byte_enable >> word * WORD_BYTES) &
              register.writable();
    data = request.data >> word * link_register::WORD_BITS;
    shown = register.get_mirrored_value() & ~enabled | data & enabled;
  endfunction

  local function bit finds_victim(sideband_packet request,
                                  output int unsigned word);
    word = 0;
    if (model.find(address_of(request, 0)) == victim()) return 1;
    word = 1;
    return is_64_bit_request(request.opcode) &&
           model.find(address_of(request, 1)) == victim();
  endfunction

  virtual function void restart();
    super.restart();
    if (!link.registers_survived) shows_wrong = 0;
  endfunction

  local function sideband_packet accept_all(sideband_packet packet);
    sideband_packet changed;
    if (is_register_request(packet.opcode) &&
        !is_register_read(packet.opcode) && finds_part(packet))
      open[packet.tag] = packet;
    if (!is_completion(packet.opcode) || !open.exists(packet.tag))
      return packet;
    open.delete(packet.tag);
    if (packet.status != SidebandStatusUnsupportedRequest) return packet;
    if (!$cast(changed, packet.clone())) `uvm_fatal("clone", "not a packet")
    changed.status = SidebandStatusSuccessfulCompletion;
    fault.moments++;
    return changed;
  endfunction

  local function bit finds_part(sideband_packet request);
    return is_64_bit_request(request.opcode) &&
           model.find(address_of(request, 0)) == model.part_capability;
  endfunction

  virtual function void write_protocol(sideband_packet packet);
    if (fault.kind == RegisterFaultRefusesLess) begin
      super.write_protocol(accept_all(packet));
      return;
    end
    if (fault.kind inside {RegisterFaultLeavesProtocolPart,
                           RegisterFaultLeavesProtocolCapability}) begin
      if (!shows_wrong) shown = victim().get_mirrored_value();
      super.write_protocol(packet);
      mix_up(packet);
      return;
    end
    if (fault.kind == RegisterFaultTakesRefusedWrite) begin
      super.write_protocol(packet);
      if (is_completion(packet.opcode)) shows_wrong = 0;
      mix_up(packet);
      return;
    end

    // Part that belongs to the remote accepts the bytes of this write
    if (fault.kind inside {RegisterFaultTakesRemotePart, RegisterFaultTakesRemoteCapability}) begin
      super.write_protocol(packet);
      if (is_completion(packet.opcode) && shows_wrong)
        shown = victim().get_mirrored_value();
      return;
    end
    super.write_protocol(spoil(packet, RegisterFaultRefusesProtocolAccess,
                               RegisterFaultChangesProtocolValue, RegisterFaultLosesProtocolBytes));
  endfunction

  // Refuses, changes or loses bytes of an access, for the side that the packet
  // is from
  local function sideband_packet spoil(sideband_packet packet,
                                       register_fault_e refuses,
                                       register_fault_e changes,
                                       register_fault_e loses);
    sideband_packet changed;
    if (!(fault.kind inside {refuses, changes, loses})) return packet;
    if (!$cast(changed, packet.clone())) `uvm_fatal("clone", "not a packet")
    if (is_register_request(packet.opcode)) begin
      open[packet.tag] = packet;
      if (fault.kind == loses && !is_register_read(packet.opcode)) begin
        changed.data = ~packet.data;
        fault.moments += is_partial(packet);
      end
    end else if (is_completion(packet.opcode) && !packet.is_stall() &&
                 open.exists(packet.tag)) begin
      if (packet.status == SidebandStatusSuccessfulCompletion)
        spoil_answer(changed, refuses, changes);
      open.delete(packet.tag);
    end
    return changed;
  endfunction

  local function bit is_partial(sideband_packet packet);
    link_register register = model.find(address_of(packet, 0));
    return register != null &&
           (register.partly_written(packet.byte_enable) & register.judged) != 0;
  endfunction

  local function void spoil_answer(sideband_packet changed,
                                   register_fault_e refuses,
                                   register_fault_e changes);
    if (fault.kind == refuses) begin
      changed.status = SidebandStatusUnsupportedRequest;
      fault.moments++;
    end
    if (fault.kind == changes &&
        is_register_read(open[changed.tag].opcode)) begin
      changed.data = ~changed.data;
      fault.moments++;
    end
  endfunction
endclass
