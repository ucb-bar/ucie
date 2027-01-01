// Runs each of the small sequences once, as a first test would use them
class layer_selftest_directed_test
    #(type agent_t = int, type config_t = int) extends
    layer_selftest_test #(agent_t, config_t);
  `uvm_component_param_utils(layer_selftest_directed_test #(agent_t, config_t))

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    enter(RequestActive, StatusActive);
    fork
      send_flits(env.m_upper_agent.sequencer);
      send_flits(env.m_lower_agent.sequencer);
      send_packet(env.m_upper_agent.sequencer);
      send_packet(env.m_lower_agent.sequencer);
    join
    enter(RequestRetrain, StatusRetrain);
    enter(RequestActive, StatusActive);

    // Power management is refused, and the driver returns to Active
    enter(RequestL1, StatusActivePmnak);
    enter(RequestLinkReset, StatusLinkReset);
    enter(RequestActive, StatusActive);
    enter(RequestDisabled, StatusDisabled);
    #DRAIN_TIME;
  endtask

  local task enter(state_request_e goal, state_status_e wanted);
    layer_state_sequence change =
        layer_state_sequence::type_id::create("change");
    change.goal = goal;
    change.start(env.m_upper_agent.sequencer);
    if (change.final_status != wanted)
      `uvm_error("directed", $sformatf("expected %s, actual %s", wanted.name(),
                                       change.final_status.name()))
  endtask

  local task send_flits(layer_sequencer sequencer);
    layer_data_sequence burst = layer_data_sequence::type_id::create("burst");
    if (!burst.randomize()) `uvm_fatal("randomize", "burst")
    burst.start(sequencer);
    if (burst.lost != 0)
      `uvm_error("directed", $sformatf("expected no Flit lost, actual %0d",
                                       burst.lost))
  endtask

  local task send_packet(layer_sequencer sequencer);
    layer_packet_sequence packet =
        layer_packet_sequence::type_id::create("packet");
    packet.start(sequencer);
  endtask
endclass
