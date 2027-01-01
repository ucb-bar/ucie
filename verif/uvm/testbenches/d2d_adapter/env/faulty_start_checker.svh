// Checker of the training start by software, with a planted fault. It reads the
// bit or the pin wrong, as if the design had shown it
class faulty_start_checker extends training_start_checker;
  local register_fault fault;

  // Set without a known cause, and never cleared again
  local bit is_stuck;

  `uvm_component_utils(faulty_start_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  protected virtual function void judge(register_bus_item item, logic pin);
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    case (fault.kind)
      RegisterFaultLosesTrainingStart:
        if (expected == ExpectationSet) changed.data[START_TRAINING] = 0;
      RegisterFaultHidesTrainingStart: if (expected == ExpectationSet) pin = 0;
      RegisterFaultTakesStartInTraining:
        if (expected == ExpectationIgnored) changed.data[START_TRAINING] = 1;
      RegisterFaultKeepsStartAfterTraining:
        if (expected == ExpectationOver) changed.data[START_TRAINING] = 1;
      RegisterFaultKeepsUnknownStart: begin
        if (expected == ExpectationAny) is_stuck = 1;
        if (is_stuck) changed.data[START_TRAINING] = 1;
      end
      RegisterFaultKeepsStartAfterError:
        if (expected == ExpectationFailed) changed.data[START_TRAINING] = 1;
      RegisterFaultInventsTrainingStart:
        if (!(expected inside {ExpectationAny, ExpectationSet})) pin = 1;
      default: ;
    endcase
    fault.moments += pin !== training_state_vif.start_request ||
                     changed.data !== item.data &&
                     (fault.kind != RegisterFaultKeepsUnknownStart || expected == ExpectationOver);
    super.judge(changed, pin);
  endfunction

  protected virtual function void judge_wants(
      bit [link_register::WORD_BITS-1:0] data, logic active, logic retrain);
    if (fault.kind == RegisterFaultHidesStartFromProtocol && data[START_TRAINING]) begin
      active = 0;
      fault.moments++;
    end
    if (fault.kind == RegisterFaultHidesRetrainFromProtocol && data[RETRAIN_LINK]) begin
      retrain = 0;
      fault.moments++;
    end
    super.judge_wants(data, active, retrain);
  endfunction
endclass
