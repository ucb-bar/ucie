// Sends every opcode that isn't a completion once, including the undefined
// ones. A packet is also cut off, within its header, after it and within its
// data. The block has to report one error for each packet.
class protocol_unexpected_packet_test extends protocol_robustness_test;
  local protocol_broken_header_checker judge;

  `uvm_component_utils(protocol_unexpected_packet_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    judge = protocol_broken_header_checker::type_id::create("judge", this);
  endfunction

  // Test sends these packets on purpose, and their credits are not
  // returned. The checks of the Adapter's packets are disabled, and those of
  // the block's response stay enabled.
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    uvm_component parts[$];
    super.end_of_elaboration_phase(phase);
    env.monitor.watchers.push_back(judge);
    env.m_fdi_agent.monitor.packet_checker.set_report_severity_action(UVM_ERROR,
                                                              UVM_NO_ACTION);
    env.m_fdi_agent.m_fdi_monitor.packet_checker.set_report_severity_action(
        UVM_ERROR, UVM_NO_ACTION);
    uvm_top.find_all({env.m_fdi_agent.get_full_name(), ".*"}, parts);

    // Packet that is cut off is an Adapter error as well
    foreach (parts[i]) begin
      parts[i].set_report_id_action("fdi_layer_config_credits_all_returned",
                                    UVM_NO_ACTION);
      parts[i].set_report_id_action("fdi_layer_config_phases_consecutive",
                                    UVM_NO_ACTION);
    end
  endfunction

  localparam bit [4:0] RESERVED_CODE = 5'b00110;

  virtual task run_stimulus();
    protocol_adapter_driver driver;
    bit [4:0] cases[$];
    int cuts[$] = '{0, 1};
    for (int unsigned code = 0; code < 32; code++)
      if (!is_completion(code)) cases.push_back(code);
    cases.shuffle();
    if (!$cast(driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not the Adapter of this testbench")
    foreach (cuts[i]) begin
      protocol_unexpected_packet_sequence one =
          protocol_unexpected_packet_sequence::type_id::create("one");
      one.opcode = RESERVED_CODE;
      one.is_cut = 1;
      one.data_phases = cuts[i];
      one.driver = driver;
      one.judge = judge;
      clock_reset_vif.apply_reset();
      one.start(env.virtual_sequencer);
    end
    begin
      protocol_unexpected_packet_sequence one =
          protocol_unexpected_packet_sequence::type_id::create("one");

      // Joined with the next packet it is an error with any parity
      one.opcode = RESERVED_CODE;
      one.is_cut_in_header = 1;
      one.driver = driver;
      one.judge = judge;
      clock_reset_vif.apply_reset();
      one.start(env.virtual_sequencer);
    end
    foreach (cases[i]) begin
      protocol_unexpected_packet_sequence one =
          protocol_unexpected_packet_sequence::type_id::create("one");
      one.opcode = cases[i];
      one.has_bad_data_parity = $urandom_range(1);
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
