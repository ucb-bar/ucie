// Protocol Layer breaks the receiver handshake
class adapter_careless_receiver_test extends adapter_base_test;
  `uvm_component_utils(adapter_careless_receiver_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    expected_error_catcher broken_rules =
        expected_error_catcher::type_id::create("broken_rules");
    fdi_protocol_driver::type_id::set_type_override(
        careless_receiver_driver::get_type());
    super.build_phase(phase);
    broken_rules.tolerated_ids = '{"fdi_receiver_status_rise",
                                   "fdi_receiver_status_fall"};
    uvm_report_cb::add(null, broken_rules);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_careless_receiver_sequence stimulus =
        adapter_careless_receiver_sequence::type_id::create("stimulus");
    if (!$cast(stimulus.driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not replaced")
    return stimulus;
  endfunction
endclass
