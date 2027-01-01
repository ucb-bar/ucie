// Checker of the runtime test with a planted fault. It changes a pin to the PHY
// or a bit that software reads
class faulty_link_test_checker extends link_test_checker;
  local register_fault fault;

  `uvm_component_utils(faulty_link_test_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual task run_phase(uvm_phase phase);
    training_state_vif.busy_low = fault.kind == RegisterFaultHidesBusyFromPhy;
    training_state_vif.change_flip = fault.kind == RegisterFaultMissesChange;
    super.run_phase(phase);
  endtask

  // Value that software reads
  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    if (!item.is_write && register == model.link_test_status)
      case (fault.kind)
        RegisterFaultHidesBusy:                        set_bit(changed, LINK_TEST_BUSY, 0);
        RegisterFaultKeepsBusy, RegisterFaultKeepsBusyOnceTried:
          set_bit(changed, LINK_TEST_BUSY, 1);
        RegisterFaultKeepsBusyInTrainError:
          if (training_state_vif.state == MainStateTrainError)
            set_bit(changed, LINK_TEST_BUSY, 1);
        RegisterFaultHidesBusyOnceTaken:
          if (is_being_tried()) set_bit(changed, LINK_TEST_BUSY, 0);
        default: ;
      endcase
    if (!item.is_write && register == model.link_test_control &&
        fault.kind == RegisterFaultKeepsStart) set_bit(changed, LINK_TEST_START, 1);
    super.write_bus(changed);
  endfunction

  local function void set_bit(register_bus_item item, int unsigned index,
                              bit value);
    fault.moments += item.data[index] != value;
    item.data[index] = value;
  endfunction

  protected virtual function void judge_change(logic actual);
    fault.moments += fault.kind == RegisterFaultMissesChange;
    super.judge_change(actual);
  endfunction

  protected virtual function void judge_busy_pin(register_bus_item item,
                                                 logic actual);
    fault.moments += fault.kind == RegisterFaultHidesBusyFromPhy &&
                     item.data[LINK_TEST_BUSY];
    super.judge_busy_pin(item, actual);
  endfunction
endclass
