// Completions without a request, some with a parity error, and requests from
// the Adapter
class protocol_completion_test extends protocol_robustness_test;
  `uvm_component_utils(protocol_completion_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Test causes the parity errors, the reserved destinations, the requests,
  // and the missing credits for these requests. All other checks cover the
  // response of the block.
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    string ours[$] = '{"sideband_packet_allowed_on_fdi", "sideband_packet_source_legal",
                       "sideband_packet_destination_legal",
                       "fdi_layer_config_credits_all_returned",
                       "sideband_packet_reserved_fields_zero"};
    uvm_component parts[$];
    super.end_of_elaboration_phase(phase);
    env.m_fdi_agent.m_fdi_monitor.packet_checker.checks_parity = 0;
    uvm_top.find_all({env.m_fdi_agent.get_full_name(), ".*"}, parts);
    foreach (parts[i])
      foreach (ours[j])
        parts[i].set_report_id_action(ours[j], UVM_NO_ACTION);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_completion_sequence::type_id::create("stimulus");
  endfunction
endclass
