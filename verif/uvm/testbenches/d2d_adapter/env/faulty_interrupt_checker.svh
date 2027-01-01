// Checker of the interrupts with a planted fault. It holds one of them low or
// high between the design and the pin
class faulty_interrupt_checker extends interrupt_checker;
  local register_fault fault;

  `uvm_component_utils(faulty_interrupt_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual task run_phase(uvm_phase phase);
    for (int unsigned i = 0; i < INTERRUPTS; i++) begin
      interrupt_vif.stuck_low[i] = fault.kind == hiding_fault(interrupt_e'(i));
      interrupt_vif.stuck_high[i] = fault.kind == forcing_fault(interrupt_e'(i));
    end
    super.run_phase(phase);
  endtask

  protected virtual function logic seen_level(interrupt_e index);
    fault.moments += interrupt_vif.level[index] !== interrupt_vif.driven[index];
    return super.seen_level(index);
  endfunction

  local function register_fault_e hiding_fault(interrupt_e index);
    case (index)
      InterruptLinkEvent: return RegisterFaultHidesLinkEventInterrupt;
      InterruptLinkError: return RegisterFaultHidesLinkErrorInterrupt;
      InterruptTraining:  return RegisterFaultHidesTrainingInterrupt;
      default:            return RegisterFaultHidesWordErrorInterrupt;
    endcase
  endfunction

  local function register_fault_e forcing_fault(interrupt_e index);
    case (index)
      InterruptLinkEvent: return RegisterFaultForcesLinkEventInterrupt;
      InterruptLinkError: return RegisterFaultForcesLinkErrorInterrupt;
      InterruptTraining:  return RegisterFaultForcesTrainingInterrupt;
      default:            return RegisterFaultForcesWordErrorInterrupt;
    endcase
  endfunction
endclass
