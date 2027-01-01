// Checker of Link Status with a planted fault. It reads one of the fields
// wrong, as if the design had shown it
class faulty_condition_checker extends link_condition_checker;
  local register_fault fault;

  `uvm_component_utils(faulty_condition_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
    case (fault.kind)
      RegisterFaultIgnoresRequestedWidth: training_state_vif.asked_fault = AskedFaultNever;
      RegisterFaultInvertsRequestedWidth: training_state_vif.asked_fault = AskedFaultInverted;
      RegisterFaultTakesRequestedTooSoon: training_state_vif.asked_fault = AskedFaultFromStart;
      default:                            ;
    endcase
  endfunction

  // These three faults change a pin of the PHY. They can be detected once a
  // narrower link is shown as the choice of the wrong side
  protected virtual function void note_narrower_link();
    fault.moments += training_state_vif.shown_as_asked !== training_state_vif.width_is_asked;
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    if (!item.is_write && register == model.link_status)
    begin
      changed.data = spoil(item.data);
      if (fault.kind == RegisterFaultForgetsFdiInRetrain && waits_for_fdi(item))
        changed.data[LINK_TRAINS] = 0;
    end
    if (!item.is_write && register == model.correctable_status &&
        fault.kind == RegisterFaultShowsRetryError) changed.data |= 1;
    fault.moments += changed.data !== item.data &&
                     (register != model.link_status || meets_rule(item));
    super.write_bus(changed);
  endfunction

  // Field without a meaning can have any value
  local function bit meets_rule(register_bus_item item);
    if (fault.kind inside {RegisterFaultInvertsTraining, RegisterFaultForgetsFdiInRetrain})
      return 1;
    if (fault.kind inside {RegisterFaultHidesBandwidthChange, RegisterFaultHidesChangeInRetrain,
                           RegisterFaultHidesChangeAtOnce, RegisterFaultHidesChangeAfter1,
                           RegisterFaultHidesChangeAfter2, RegisterFaultHidesChangeAfter3,
                           RegisterFaultHidesChangeOfCutRetrain,
                           RegisterFaultHidesChangeBeforeLinkReset,
                           RegisterFaultHidesChangeBeforeControllerReset,
                           RegisterFaultHidesChangeToTarget})
      return bandwidth_change.must_be_set(item.start_time);
    if (fault.kind == RegisterFaultHidesEndOfWorseLink)
      return link_end.must_be_set(item.start_time);
    if (fault.kind inside {RegisterFaultInventsBandwidthChange, RegisterFaultCountsSoftwareRepair,
                           RegisterFaultInventsChangeOfCutRetrain})
      return may_judge_no_change();
    return is_up(item);
  endfunction

  // No earlier change may keep the bit set
  local function bit leaves_after(int clocks);
    return is_only_change && !was_cut_retrain && fdi_left_after == clocks;
  endfunction

  local function logic [31:0] spoil(logic [31:0] data);
    case (fault.kind)
      RegisterFaultChangesLinkWidth:     data[STATUS_WIDTH_LSB] ^= 1;
      RegisterFaultChangesLinkSpeed:     data[STATUS_SPEED_LSB] ^= 1;
      RegisterFaultInvertsTraining:      data[LINK_TRAINS] ^= 1;
      RegisterFaultShowsUnusedFeature:   data[1] = 1;
      RegisterFaultHidesBandwidthChange: data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultHidesChangeInRetrain:
        if (fdi_at_change === StatusRetrain) data[BANDWIDTH_CHANGED] = 0;

      // FDI goes down as RDI returns or right after it
      RegisterFaultHidesChangeAtOnce: if (leaves_after(0)) data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultHidesChangeAfter1: if (leaves_after(1)) data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultHidesChangeAfter2: if (leaves_after(2)) data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultHidesChangeAfter3: if (leaves_after(3)) data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultHidesChangeOfCutRetrain:
        if (is_only_change && was_cut_retrain) data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultHidesChangeBeforeLinkReset:
        if (is_only_change && was_cut_retrain &&
            cut_state == StatusLinkReset) data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultHidesChangeBeforeControllerReset:
        if (is_only_change && was_cut_retrain && cut_state == StatusReset)
          data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultHidesChangeToTarget:
        if (is_only_change && hit_target) data[BANDWIDTH_CHANGED] = 0;
      RegisterFaultCountsSoftwareRepair:   if (was_repair) data[BANDWIDTH_CHANGED] = 1;
      RegisterFaultHidesEndOfWorseLink:    data[LINK_STATUS_CHANGED] = 0;
      RegisterFaultInventsBandwidthChange: data[BANDWIDTH_CHANGED] = 1;
      RegisterFaultInventsChangeOfCutRetrain:
        if (was_cut_retrain) data[BANDWIDTH_CHANGED] = 1;
      default: ;
    endcase
    return data;
  endfunction
endclass
