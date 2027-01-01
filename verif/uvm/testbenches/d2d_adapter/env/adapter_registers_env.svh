// Adapter environment with software on the register bus
class adapter_registers_env extends adapter_env;
  register_bus_agent m_register_bus_agent;

  // For tests. The checker has its own copy
  link_register_model model;
  register_value_checker value_checker;
  mailbox_register_monitor mailbox_monitor;
  software_mailbox_driver mailbox_software;
  uvm_sequencer #(mailbox_access) mailbox_sequencer;
  link_status_checker status_checker;
  receiver_overflow_checker overflow_judge;
  training_start_checker start_judge;
  phy_setting_checker setting_judge;
  trainer_flag_checker flag_judge;
  capability_log_checker capability_checker;
  error_signal_checker signal_judge;
  link_condition_checker condition_judge;
  phy_log_checker phy_judge;
  link_test_checker test_judge;
  vendor_register_checker vendor_judge;
  register_answer_checker answer_judge;
  interrupt_checker interrupt_judge;
  register_rule_coverage register_rules;

  `uvm_component_utils(adapter_registers_env)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    m_register_bus_agent = register_bus_agent::type_id::create("m_register_bus_agent", this);
    model = create_link_registers("registers_by_name");
    value_checker =
        register_value_checker::type_id::create("value_checker", this);
    value_checker.cfg = cfg;
    mailbox_monitor =
        mailbox_register_monitor::type_id::create("mailbox_monitor", this);
    mailbox_software =
        software_mailbox_driver::type_id::create("mailbox_software", this);
    mailbox_sequencer = uvm_sequencer #(mailbox_access)::type_id::create(
        "mailbox_sequencer", this);
    value_checker.link = collector.link;
    collector.watchers.push_back(value_checker);
    status_checker =
        link_status_checker::type_id::create("status_checker", this);
    status_checker.cfg = cfg;
    status_checker.link = collector.link;
    status_checker.exchange_checker = exchange_checker;
    status_checker.message_checker = message_checker;
    status_checker.mailbox_judge = mailbox_judge;
    collector.watchers.push_back(status_checker);
    capability_checker = capability_log_checker::type_id::create(
        "capability_checker", this);
    capability_checker.cfg = cfg;
    capability_checker.link = collector.link;
    collector.watchers.push_back(capability_checker);
    signal_judge = error_signal_checker::type_id::create("signal_judge", this);
    signal_judge.cfg = cfg;
    signal_judge.link = collector.link;
    signal_judge.value_checker = value_checker;
    signal_judge.status_checker = status_checker;
    signal_judge.hierarchy_checker = hierarchy_checker;
    status_checker.signal_judge = signal_judge;
    collector.watchers.push_back(signal_judge);
    condition_judge =
        link_condition_checker::type_id::create("condition_judge", this);
    condition_judge.cfg = cfg;
    condition_judge.link = collector.link;
    collector.watchers.push_back(condition_judge);
    phy_judge = phy_log_checker::type_id::create("phy_judge", this);
    phy_judge.cfg = cfg;
    phy_judge.link = collector.link;
    collector.watchers.push_back(phy_judge);
    start_judge = training_start_checker::type_id::create("start_judge", this);
    start_judge.cfg = cfg;
    start_judge.link = collector.link;
    collector.watchers.push_back(start_judge);
    setting_judge = phy_setting_checker::type_id::create("setting_judge", this);
    setting_judge.cfg = cfg;
    setting_judge.link = collector.link;
    collector.watchers.push_back(setting_judge);
    flag_judge = trainer_flag_checker::type_id::create("flag_judge", this);
    flag_judge.cfg = cfg;
    flag_judge.link = collector.link;
    collector.watchers.push_back(flag_judge);
    overflow_judge =
        receiver_overflow_checker::type_id::create("overflow_judge", this);
    overflow_judge.cfg = cfg;
    overflow_judge.link = collector.link;
    collector.watchers.push_back(overflow_judge);
    test_judge = link_test_checker::type_id::create("test_judge", this);
    test_judge.cfg = cfg;
    test_judge.link = collector.link;
    collector.watchers.push_back(test_judge);
    vendor_judge =
        vendor_register_checker::type_id::create("vendor_judge", this);
    vendor_judge.cfg = cfg;
    vendor_judge.link = collector.link;
    collector.watchers.push_back(vendor_judge);
    answer_judge =
        register_answer_checker::type_id::create("answer_judge", this);
    answer_judge.cfg = cfg;
    answer_judge.link = collector.link;
    collector.watchers.push_back(answer_judge);
    interrupt_judge =
        interrupt_checker::type_id::create("interrupt_judge", this);
    interrupt_judge.cfg = cfg;
    interrupt_judge.link = collector.link;
    collector.watchers.push_back(interrupt_judge);
    register_rules =
        register_rule_coverage::type_id::create("register_rules", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    software_register_driver software_driver;
    super.connect_phase(phase);
    if (!$cast(software_driver, m_adapter_register_agent.driver))
      `uvm_fatal("factory", "expected software in place of the pin driver")
    software_driver.bus_sequencer = m_register_bus_agent.sequencer;
    mailbox_software.bus_sequencer = m_register_bus_agent.sequencer;
    mailbox_software.model = model;
    mailbox_software.adapter_register_vif =
        software_driver.adapter_register_vif;
    mailbox_software.seq_item_port.connect(mailbox_sequencer.seq_item_export);
    virtual_sequencer.mailbox_sequencer = mailbox_sequencer;
    connect_registers();
  endfunction

  // PHY trains no faster than the limit that software set
  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      forever begin
        bit [3:0] wanted =
            value_checker.model.link_control.get_mirrored_value() >> WANTED_LSB;
        cfg.m_rdi_agent_cfg.fastest_speed = wanted > layer_speed_pins::FASTEST
            ? layer_speed_pins::FASTEST : wanted;
        @(m_rdi_agent.link.status);
      end
    join
  endtask

  local function void connect_registers();
    link_register_adapter adapter =
        link_register_adapter::type_id::create("adapter");
    model.default_map.set_sequencer(m_register_bus_agent.sequencer, adapter);
    model.default_map.set_auto_predict(1);
    m_register_bus_agent.request_port.connect(value_checker.bus_request_imp);
    m_register_bus_agent.access_port.connect(value_checker.bus_imp);
    m_fdi_agent.packet_port.connect(value_checker.protocol_imp);
    m_register_bus_agent.access_port.connect(status_checker.bus_imp);
    status_checker.model = value_checker.model;
    m_register_bus_agent.access_port.connect(capability_checker.bus_imp);
    capability_checker.model = value_checker.model;
    signal_judge.model = value_checker.model;
    signal_judge.fdi_link = m_fdi_agent.link;
    signal_judge.rdi_link = m_rdi_agent.link;
    value_checker.choice_port.connect(signal_judge.choice_imp);
    m_register_bus_agent.access_port.connect(condition_judge.bus_imp);
    condition_judge.model = value_checker.model;
    connect_overflows();
    m_register_bus_agent.access_port.connect(start_judge.bus_imp);
    m_register_bus_agent.access_port.connect(setting_judge.bus_imp);
    m_register_bus_agent.access_port.connect(flag_judge.bus_imp);
    m_fdi_agent.packet_port.connect(start_judge.protocol_imp);
    m_fdi_agent.packet_port.connect(setting_judge.protocol_imp);
    start_judge.model = value_checker.model;
    m_register_bus_agent.access_port.connect(phy_judge.bus_imp);
    phy_judge.model = value_checker.model;
    m_register_bus_agent.access_port.connect(test_judge.bus_imp);
    test_judge.model = value_checker.model;
    m_register_bus_agent.access_port.connect(vendor_judge.bus_imp);
    m_fdi_agent.packet_port.connect(vendor_judge.protocol_imp);
    vendor_judge.model = value_checker.model;
    m_fdi_agent.packet_port.connect(answer_judge.protocol_imp);
    answer_judge.model = value_checker.model;
    m_register_bus_agent.access_port.connect(interrupt_judge.bus_imp);
    m_fdi_agent.packet_port.connect(interrupt_judge.protocol_imp);
    interrupt_judge.model = value_checker.model;
    mailbox_monitor.model = value_checker.model;
    mailbox_monitor.value_checker = value_checker;
    mailbox_judge.order_port.connect(mailbox_monitor.order_imp);
    m_register_bus_agent.request_port.connect(mailbox_monitor.bus_request_imp);
    m_register_bus_agent.access_port.connect(mailbox_monitor.bus_imp);
    mailbox_monitor.started_port.connect(mailbox_judge.started_imp);
    mailbox_monitor.finished_port.connect(mailbox_judge.finished_imp);
    mailbox_monitor.finished_port.connect(mailbox_cover.analysis_export);
    mailbox_judge.reset_port.connect(mailbox_cover.reset_imp);
    value_checker.rule_port.connect(register_rules.value_imp);
    status_checker.rule_port.connect(register_rules.status_imp);
    capability_checker.rule_port.connect(register_rules.log_imp);
    signal_judge.rule_port.connect(register_rules.error_imp);
    condition_judge.rule_port.connect(register_rules.condition_imp);
    phy_judge.rule_port.connect(register_rules.phy_imp);
    start_judge.rule_port.connect(register_rules.start_imp);
    setting_judge.rule_port.connect(register_rules.setting_imp);
    flag_judge.rule_port.connect(register_rules.flag_imp);
    overflow_judge.rule_port.connect(register_rules.overflow_imp);
    test_judge.rule_port.connect(register_rules.test_imp);
    vendor_judge.rule_port.connect(register_rules.vendor_imp);
    answer_judge.rule_port.connect(register_rules.answer_imp);
    interrupt_judge.rule_port.connect(register_rules.interrupt_imp);
  endfunction

  local function void connect_overflows();
    m_register_bus_agent.access_port.connect(overflow_judge.bus_imp);
    overflow_judge.model = value_checker.model;
    overflow_judge.value_checker = value_checker;
    overflow_judge.status_checker = status_checker;
    overflow_judge.hierarchy_checker = hierarchy_checker;
    overflow_judge.buses[OverflowKindFdiBuffer] = m_fdi_agent.monitor.config_checker;
    overflow_judge.senders[OverflowKindFdiBuffer] = LayerRoleUpper;
    overflow_judge.buses[OverflowKindRdiBuffer] = m_rdi_agent.monitor.config_checker;
    overflow_judge.senders[OverflowKindRdiBuffer] = LayerRoleLower;
  endfunction
endclass
