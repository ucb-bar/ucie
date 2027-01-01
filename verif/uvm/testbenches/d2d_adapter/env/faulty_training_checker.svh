// Checker of pl_phyinrecenter with a planted fault. It receives a pin that
// rises too late or stays high
class faulty_training_checker extends training_pin_checker;
  access_fault_e fault;
  int unsigned   moments;

  `uvm_component_utils(faulty_training_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault set for this checker")
  endfunction

  // Link trains, and FDI doesn't show it with pl_inband_pres yet
  local function bit is_early(layer_pins_s now);
    return now.pl_state_sts === StatusReset && !now.pl_inband_pres;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    layer_pins_s changed = now;
    if (fault == AccessFaultHidesTraining && is_early(now)) changed.pl_phyinrecenter = 0;
    if (fault == AccessFaultHidesRetraining && now.pl_state_sts === StatusRetrain)
      changed.pl_phyinrecenter = 0;
    if (fault == AccessFaultKeepsTraining && is_active(now.pl_state_sts))
      changed.pl_phyinrecenter = 1;
    moments += changed !== now;
    super.check_clock(past, changed);
  endfunction
endclass
