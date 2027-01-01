// Checker of the answers with a planted fault, in which one register refuses
// only the remote or only the Protocol Layer
class faulty_answer_checker extends register_answer_checker;
  local register_fault fault;
  local bit [ADDRESS_BITS-1:0] victim;

  `uvm_component_utils(faulty_answer_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    bit [ADDRESS_BITS-1:0] addresses[$];
    super.start_of_simulation_phase(phase);
    vendor_register_map::find_built(model, addresses);
    victim = addresses[$urandom_range(addresses.size() - 1)];
    if (fault.kind inside {RegisterFaultRefusesOneRegister, RegisterFaultRefusesOneFromProtocol})
      `uvm_info("refused_register", $sformatf("0x%0h", victim), UVM_LOW)
  endfunction

  protected virtual function void judge_answer(sideband_packet request,
                                               bit is_accepted,
                                               register_answer_rule_e way);
    bit is_hit = bus_address_of(model, request, 0) == victim ||
                 is_64_bit_request(request.opcode) &&
                 bus_address_of(model, request, 1) == victim;
    register_fault_e culprit =
        way == RegisterAnswerAnswersRemote ? RegisterFaultRefusesOneRegister
                              : RegisterFaultRefusesOneFromProtocol;
    bit is_refused = is_hit && fault.kind == culprit;
    fault.moments += is_refused;
    super.judge_answer(request, is_accepted && !is_refused, way);
  endfunction
endclass
