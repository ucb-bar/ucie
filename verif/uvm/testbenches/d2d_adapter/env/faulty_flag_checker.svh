// Checker of the trainer's flags with a planted fault. Software reads the flags
// wrong
class faulty_flag_checker extends trainer_flag_checker;
  local register_fault fault;

  `uvm_component_utils(faulty_flag_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual function void write_bus(register_bus_item item);
    bit value = fault.kind == RegisterFaultKeepsTrainerFlag;
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    if (fault.kind inside {RegisterFaultHidesTrainerFlag, RegisterFaultKeepsTrainerFlag} &&
        !item.is_write && item.address == SHOWN_WORDS[ShownWordTrainStatus])
      foreach (FLAG_BITS[i]) begin
        fault.moments += item.data[FLAG_BITS[i]] != value;
        changed.data[FLAG_BITS[i]] = value;
      end
    super.write_bus(changed);
  endfunction
endclass
