// Inverts each of the five opcode bits for every opcode without data, one at a
// time and each after a reset. Many of the results announce data that never
// arrives.
class protocol_broken_header_test extends protocol_robustness_test;
  localparam int unsigned OPCODE_BITS = 5;

  local protocol_broken_header_checker judge;

  `uvm_component_utils(protocol_broken_header_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    judge = protocol_broken_header_checker::type_id::create("judge", this);
    judge.cfg = cfg;
  endfunction

  // Test sends the header without its data on purpose, and the shared bus
  // checks would report that as an Adapter error
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    uvm_component parts[$];
    super.end_of_elaboration_phase(phase);
    env.monitor.watchers.push_back(judge);
    env.m_fdi_agent.m_fdi_monitor.packet_checker.set_report_severity_action(
        UVM_ERROR, UVM_NO_ACTION);
    uvm_top.find_all({env.m_fdi_agent.get_full_name(), ".*"}, parts);
    foreach (parts[i])
      parts[i].set_report_id_action("fdi_layer_config_phases_consecutive",
                                    UVM_NO_ACTION);
  endfunction

  virtual task run_stimulus();
    protocol_adapter_driver driver;
    sideband_opcode_e without_data[$] = '{
        SidebandOpcodeMemoryRead32, SidebandOpcodeDmsRead32, SidebandOpcodeConfigurationRead32,
        SidebandOpcodeMemoryRead64,
        SidebandOpcodeDmsRead64, SidebandOpcodeConfigurationRead64,
        SidebandOpcodeCompletionWithoutData,
        SidebandOpcodeMessageWithoutData, SidebandOpcodeManagementWithoutData};
    int unsigned cases[$];
    if (!$cast(driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not the Adapter of this testbench")
    for (int unsigned i = 0; i < without_data.size() * OPCODE_BITS; i++)
      cases.push_back(i);
    cases.shuffle();
    foreach (cases[i]) begin
      protocol_broken_header_sequence one =
          protocol_broken_header_sequence::type_id::create("one");
      one.opcode = without_data[cases[i] / OPCODE_BITS];
      one.wrong_bit = cases[i] % OPCODE_BITS;
      one.driver = driver;
      one.judge = judge;
      clock_reset_vif.apply_reset();
      one.start(env.virtual_sequencer);
    end

    // Words have to be transferred again afterwards
    clock_reset_vif.apply_reset();
    begin
      protocol_base_sequence last = create_sequence();
      if (!last.randomize()) `uvm_fatal("randomize", "stimulus")
      last.start(env.virtual_sequencer);
    end
  endtask

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_thin_sequence::type_id::create("stimulus");
  endfunction
endclass
