// Base class of the tests of the registers. Its sequences need the bus and the
// register model
virtual class register_base_test extends adapter_base_test;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  pure virtual protected function register_base_sequence
      create_register_sequence();

  protected function register_base_sequence create_reset_value_sequence();
    register_reset_value_sequence stimulus =
        register_reset_value_sequence::type_id::create("stimulus");
    if (!$cast(stimulus.software, env.m_adapter_register_agent.driver))
      `uvm_fatal("factory", "expected software in place of the pin driver")
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction

  protected function register_base_sequence create_target_default_sequence();
    register_target_default_sequence stimulus =
        register_target_default_sequence::type_id::create("stimulus");
    if (!$cast(stimulus.software, env.m_adapter_register_agent.driver))
      `uvm_fatal("factory", "expected software in place of the pin driver")
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction

  protected function register_base_sequence create_fresh_reason_sequence();
    register_fresh_reason_sequence stimulus =
        register_fresh_reason_sequence::type_id::create("stimulus");
    stimulus.clock_period = cfg.clock_period;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction

  protected function register_base_sequence create_phy_log_sequence();
    register_phy_log_sequence stimulus =
        register_phy_log_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual training_state_if)::get(
            this, "", "training_states", stimulus.training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
    if (!uvm_config_db #(virtual phy_fault_if)::get(this, "", "phy_faults",
                                                    stimulus.phy_fault_vif))
      `uvm_fatal("no_interface", "no phy_fault_if named phy_faults")
    return stimulus;
  endfunction

  protected function register_base_sequence create_training_start_sequence();
    register_training_start_sequence stimulus =
        register_training_start_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual training_state_if)::get(
            this, "", "training_states", stimulus.training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
    return stimulus;
  endfunction

  protected function register_base_sequence create_phy_setting_sequence();
    register_phy_setting_sequence stimulus =
        register_phy_setting_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual phy_setting_if)::get(
            this, "", "phy_settings", stimulus.phy_setting_vif))
      `uvm_fatal("no_interface", "no phy_setting_if named phy_settings")
    return stimulus;
  endfunction

  protected function register_base_sequence create_link_reset_sequence();
    register_link_reset_sequence stimulus =
        register_link_reset_sequence::type_id::create("stimulus");
    if (!uvm_config_db #(virtual phy_setting_if)::get(
            this, "", "phy_settings", stimulus.phy_setting_vif))
      `uvm_fatal("no_interface", "no phy_setting_if named phy_settings")
    return stimulus;
  endfunction

  protected function register_base_sequence create_pause_sequence();
    register_pause_sequence stimulus =
        register_pause_sequence::type_id::create("stimulus");
    if (!uvm_config_db #(virtual phy_setting_if)::get(
            this, "", "phy_settings", stimulus.phy_setting_vif))
      `uvm_fatal("no_interface", "no phy_setting_if named phy_settings")
    return stimulus;
  endfunction

  protected function register_base_sequence create_controller_reset_sequence();
    register_controller_reset_sequence stimulus =
        register_controller_reset_sequence::type_id::create("stimulus");
    if (!uvm_config_db #(virtual fdi_if)::get(this, "env", "vif",
                                              stimulus.fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
    stimulus.reaction_time = cfg.reaction_time();
    return stimulus;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    register_base_sequence stimulus = create_register_sequence();
    adapter_registers_env registers_env;
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!$cast(registers_env, env))
      `uvm_fatal("factory", "expected an environment with registers")
    stimulus.bus = registers_env.m_register_bus_agent.sequencer;
    stimulus.model = registers_env.model;
    return stimulus;
  endfunction
endclass
