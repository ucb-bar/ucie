// Checker of the PHY's status and logs with a planted fault. It reads some bits
// wrong, as if the design had shown them
class faulty_phy_log_checker extends phy_log_checker;
  local register_fault fault;

  `uvm_component_utils(faulty_phy_log_checker)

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
    if (!item.is_write) begin
      if (register == model.phy_status) spoil_status(changed);
      if (register == model.phy_log_0) spoil_log_0(changed);
      if (register == model.phy_log_1) spoil_log_1(changed);
    end
    super.write_bus(changed);
  endfunction

  protected virtual function void compare_error_pin(logic actual, bit is_set);
    if (fault.kind == RegisterFaultHidesErrorFromPhy) begin
      fault.moments++;
      actual = !is_set;
    end
    super.compare_error_pin(actual, is_set);
  endfunction

  local function void spoil_status(register_bus_item changed);
    if (fault.kind == RegisterFaultChangesPhyStatus) changed.data[STATUS_CLOCK_MODE] ^= 1;
    else if (fault.kind == RegisterFaultChangesAdjustment)
      changed.data[STATUS_RECALIBRATION] ^= 1;
    else if (fault.kind == RegisterFaultShowsFasterLink) changed.data[STATE_BITS] = 1;
    else return;
    fault.moments++;
  endfunction

  local function void spoil_log_0(register_bus_item changed);
    if (fault.kind == RegisterFaultChangesLanes) changed.data[LOG_REVERSAL] ^= 1;
    else if (fault.kind == RegisterFaultChangesStates) changed.data[2 * STATE_BITS] ^= 1;
    else return;
    fault.moments++;
  endfunction

  local function void spoil_log_1(register_bus_item changed);
    if (fault.kind == RegisterFaultChangesOldestState) begin
      changed.data[0] ^= 1;
      fault.moments++;
    end
    foreach (stories[i]) begin
      if (fault.kind == hiding_fault(phy_event_e'(i))) begin
        fault.moments += stories[i].must_be_set(changed.start_time);
        changed.data[PHY_EVENT_LSB + i] = 0;
      end
      if (fault.kind == RegisterFaultRestoresPhyEvent && was_cleared[i]) begin
        fault.moments += stories[i].must_be_clear();
        changed.data[PHY_EVENT_LSB + i] = 1;
      end
      if (fault.kind == RegisterFaultInventsPhyEvent && !was_cleared[i]) begin
        fault.moments += stories[i].must_be_clear();
        changed.data[PHY_EVENT_LSB + i] = 1;
      end
    end
  endfunction

  local function register_fault_e hiding_fault(phy_event_e what);
    case (what)
      PhyEventTrainingTimeout:  return RegisterFaultHidesTrainingTimeout;
      PhyEventHandshakeTimeout: return RegisterFaultHidesHandshakeTimeout;
      PhyEventRemoteLinkError:  return RegisterFaultHidesRemoteLinkError;
      default:                  return RegisterFaultHidesInternalError;
    endcase
  endfunction
endclass
