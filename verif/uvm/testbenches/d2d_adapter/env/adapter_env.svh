// Environment of the Adapter. It has the Protocol Layer above, the PHY below
// with the remote's Adapter behind it, and the registers
class adapter_env extends uvm_env;
  adapter_env_config cfg;

  fdi_agent m_fdi_agent;
  rdi_agent m_rdi_agent;
  layer_packet_agent m_remote_agent;
  layer_packet_agent m_software_agent;
  adapter_register_agent m_adapter_register_agent;
  register_target_agent m_register_target_agent;
  mailbox_agent m_mailbox_agent;
  adapter_virtual_sequencer virtual_sequencer;

  remote_adapter_model remote_adapter;
  adapter_link_checker link_checker;
  sideband_link_checker software_checker;
  adapter_event_collector collector;
  adapter_judge_watch judge_guard;
  parameter_exchange_checker exchange_checker;
  adapter_message_checker message_checker;
  link_hierarchy_checker hierarchy_checker;
  link_speed_checker speed_checker;
  training_pin_checker training_checker;
  adapter_data_scoreboard data_scoreboard;
  register_access_scoreboard access_scoreboard;
  mailbox_checker mailbox_judge;
  spoiled_packet_checker spoiled_judge;
  exit_priority_checker priority_judge;
  next_link_checker next_link_judge;
  exit_answer_checker exit_answer_judge;
  link_start_checker link_start_judge;
  rdi_stall_checker rdi_stall_judge;
  mailbox_coverage mailbox_cover;
  adapter_link_coverage link_coverage;
  data_clock_coverage clock_coverage;
  phy_pin_coverage phy_pins;
  failed_link_coverage failed_fdi;
  failed_link_coverage failed_rdi;
  register_access_coverage access_coverage;
  adapter_rule_coverage rule_coverage;

  `uvm_component_utils(adapter_env)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_config_db #(layer_config)::set(this, "m_fdi_agent", "cfg", cfg.m_fdi_agent_cfg);
    uvm_config_db #(layer_config)::set(this, "m_rdi_agent", "cfg", cfg.m_rdi_agent_cfg);
    uvm_config_db #(sideband_config)::set(this, "m_remote_agent", "cfg", cfg.m_remote_agent_cfg);
    m_fdi_agent = fdi_agent::type_id::create("m_fdi_agent", this);
    m_rdi_agent = rdi_agent::type_id::create("m_rdi_agent", this);
    uvm_config_db #(sideband_config)::set(this, "m_software_agent", "cfg",
                                          cfg.m_software_agent_cfg);
    m_remote_agent = layer_packet_agent::type_id::create("m_remote_agent", this);
    m_software_agent = layer_packet_agent::type_id::create("m_software_agent", this);
    m_adapter_register_agent = adapter_register_agent::type_id::create("m_adapter_register_agent",
                                                                       this);
    if (cfg.plays_registers) begin
      m_register_target_agent =
          register_target_agent::type_id::create("m_register_target_agent", this);
      m_mailbox_agent = mailbox_agent::type_id::create("m_mailbox_agent", this);
    end
    virtual_sequencer = adapter_virtual_sequencer::type_id::create("virtual_sequencer", this);
    remote_adapter =
        remote_adapter_model::type_id::create("remote_adapter", this);
    link_checker = adapter_link_checker::type_id::create("link_checker", this);
    link_checker.cfg = cfg.m_remote_agent_cfg;
    link_checker.env_cfg = cfg;
    software_checker =
        sideband_link_checker::type_id::create("software_checker", this);
    software_checker.cfg = cfg.m_software_agent_cfg;
    software_checker.interface_prefix = "fdi";
    build_judges();
  endfunction

  local function void build_watch();
    judge_guard = adapter_judge_watch::type_id::create("judge_guard", this);
    judge_guard.cfg = cfg;
    judge_guard.link = collector.link;
    judge_guard.scoreboard = data_scoreboard;
    collector.watchers.push_back(judge_guard);
  endfunction

  local function void build_judges();
    collector = adapter_event_collector::type_id::create("collector", this);
    exchange_checker = parameter_exchange_checker::type_id::create(
        "exchange_checker", this);
    exchange_checker.cfg = cfg;
    exchange_checker.link = collector.link;
    message_checker =
        adapter_message_checker::type_id::create("message_checker", this);
    message_checker.cfg = cfg;
    message_checker.link = collector.link;
    hierarchy_checker =
        link_hierarchy_checker::type_id::create("hierarchy_checker", this);
    hierarchy_checker.cfg = cfg;
    hierarchy_checker.link = collector.link;
    speed_checker = link_speed_checker::type_id::create("speed_checker", this);
    speed_checker.cfg = cfg;
    speed_checker.link = collector.link;
    training_checker =
        training_pin_checker::type_id::create("training_checker", this);
    training_checker.cfg = cfg.m_fdi_agent_cfg;
    data_scoreboard =
        adapter_data_scoreboard::type_id::create("data_scoreboard", this);
    data_scoreboard.cfg = cfg;
    data_scoreboard.link = collector.link;
    access_scoreboard = register_access_scoreboard::type_id::create(
        "access_scoreboard", this);
    access_scoreboard.cfg = cfg;
    access_scoreboard.link = collector.link;
    mailbox_judge = mailbox_checker::type_id::create("mailbox_judge", this);
    mailbox_judge.cfg = cfg;
    mailbox_judge.link = collector.link;
    spoiled_judge = spoiled_packet_checker::type_id::create(
        "spoiled_judge", this);
    spoiled_judge.cfg = cfg;
    spoiled_judge.link = collector.link;
    priority_judge = exit_priority_checker::type_id::create(
        "priority_judge", this);
    priority_judge.cfg = cfg;
    priority_judge.link = collector.link;
    next_link_judge = next_link_checker::type_id::create(
        "next_link_judge", this);
    next_link_judge.cfg = cfg;
    next_link_judge.link = collector.link;
    next_link_judge.message_checker = message_checker;
    exit_answer_judge = exit_answer_checker::type_id::create(
        "exit_answer_judge", this);
    exit_answer_judge.cfg = cfg;
    exit_answer_judge.link = collector.link;
    link_start_judge = link_start_checker::type_id::create(
        "link_start_judge", this);
    link_start_judge.cfg = cfg;
    link_start_judge.link = collector.link;
    rdi_stall_judge = rdi_stall_checker::type_id::create(
        "rdi_stall_judge", this);
    rdi_stall_judge.cfg = cfg;
    rdi_stall_judge.link = collector.link;
    hierarchy_checker.message_checker = message_checker;
    hierarchy_checker.spoiled_judge = spoiled_judge;
    hierarchy_checker.mailbox_judge = mailbox_judge;
    hierarchy_checker.exchange_checker = exchange_checker;
    hierarchy_checker.priority_judge = priority_judge;
    mailbox_cover = mailbox_coverage::type_id::create("mailbox_cover", this);
    link_coverage =
        adapter_link_coverage::type_id::create("link_coverage", this);
    link_coverage.cfg = cfg;
    link_coverage.link = collector.link;
    clock_coverage =
        data_clock_coverage::type_id::create("clock_coverage", this);
    phy_pins = phy_pin_coverage::type_id::create("phy_pins", this);
    failed_fdi = failed_link_coverage::type_id::create("failed_fdi", this);
    failed_rdi = failed_link_coverage::type_id::create("failed_rdi", this);
    clock_coverage.cfg = cfg;
    clock_coverage.link = collector.link;
    access_coverage =
        register_access_coverage::type_id::create("access_coverage", this);
    access_coverage.link = collector.link;
    rule_coverage =
        adapter_rule_coverage::type_id::create("rule_coverage", this);
    remote_adapter.link = collector.link;
    collector.link.crossing_time = cfg.crossing_time();
    collector.watchers = '{exchange_checker, message_checker, hierarchy_checker,
                           speed_checker, data_scoreboard, access_scoreboard,
                           mailbox_judge, spoiled_judge, priority_judge,
                           next_link_judge, exit_answer_judge,
                           link_start_judge, rdi_stall_judge,
                           link_coverage, clock_coverage, access_coverage,
                           remote_adapter};
    build_watch();
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    hierarchy_checker.fdi_link = m_fdi_agent.link;
    hierarchy_checker.rdi_link = m_rdi_agent.link;
    message_checker.rdi_link = m_rdi_agent.link;
    collector.rdi_link = m_rdi_agent.link;
    exit_answer_judge.rdi_link = m_rdi_agent.link;
    spoiled_judge.rdi_link = m_rdi_agent.link;
    training_checker.rdi_link = m_rdi_agent.link;
    training_checker.clocks_behind = cfg.crossing_clocks() +
                                     cfg.training_follow_extra;
    m_fdi_agent.monitor.add_watcher(training_checker);
    m_rdi_agent.monitor.add_watcher(phy_pins);
    m_fdi_agent.monitor.add_watcher(failed_fdi);
    m_rdi_agent.monitor.add_watcher(failed_rdi);
    connect_remote();
    connect_software();
    m_fdi_agent.event_port.connect(collector.fdi_imp);
    m_fdi_agent.flit_port.connect(collector.fdi_word_imp);
    m_fdi_agent.lone_error_port.connect(collector.fdi_word_imp);
    m_rdi_agent.event_port.connect(collector.rdi_imp);
    m_rdi_agent.flit_port.connect(collector.rdi_word_imp);
    m_rdi_agent.lone_error_port.connect(collector.rdi_word_imp);
    m_rdi_agent.packet_port.connect(collector.message_imp);
    m_rdi_agent.spoiled_port.connect(spoiled_judge.spoiled_imp);
    m_fdi_agent.spoiled_port.connect(spoiled_judge.spoiled_imp);
    m_rdi_agent.spoiled_port.connect(mailbox_judge.forged_imp);
    m_adapter_register_agent.event_port.connect(collector.register_imp);
    exchange_checker.rule_port.connect(rule_coverage.exchange_imp);
    message_checker.rule_port.connect(rule_coverage.message_imp);
    hierarchy_checker.rule_port.connect(rule_coverage.hierarchy_imp);
    speed_checker.rule_port.connect(rule_coverage.speed_imp);
    training_checker.rule_port.connect(rule_coverage.training_imp);
    data_scoreboard.rule_port.connect(rule_coverage.data_imp);
    access_scoreboard.rule_port.connect(rule_coverage.access_imp);
    mailbox_judge.rule_port.connect(rule_coverage.mailbox_imp);
    spoiled_judge.rule_port.connect(rule_coverage.spoiled_imp);
    priority_judge.rule_port.connect(rule_coverage.priority_imp);
    next_link_judge.rule_port.connect(rule_coverage.next_link_imp);
    exit_answer_judge.rule_port.connect(rule_coverage.exit_answer_imp);
    link_start_judge.rule_port.connect(rule_coverage.link_start_imp);
    rdi_stall_judge.rule_port.connect(rule_coverage.rdi_stall_imp);
    virtual_sequencer.fdi_sequencer = m_fdi_agent.sequencer;
    virtual_sequencer.rdi_sequencer = m_rdi_agent.sequencer;
    virtual_sequencer.remote_sequencer = m_remote_agent.sequencer;
    virtual_sequencer.software_sequencer = m_software_agent.sequencer;
    virtual_sequencer.register_sequencer = m_adapter_register_agent.sequencer;
    m_adapter_register_agent.driver.phy_link = m_rdi_agent.link;
    virtual_sequencer.partner = remote_adapter.partner;
  endfunction

  local function void connect_software();
    m_software_agent.bus_sequencer = m_fdi_agent.sequencer;
    m_software_agent.link_checker = software_checker;
    m_fdi_agent.event_port.connect(m_software_agent.event_imp);
    m_fdi_agent.packet_port.connect(m_software_agent.packet_imp);
    m_fdi_agent.packet_port.connect(software_checker.packet_imp);
    m_fdi_agent.packet_port.connect(access_scoreboard.local_imp);
    m_fdi_agent.packet_port.connect(access_coverage.local_imp);
    if (m_register_target_agent != null)
      m_register_target_agent.access_port.connect(access_scoreboard.target_imp);
    if (m_mailbox_agent == null) return;
    virtual_sequencer.mailbox_sequencer = m_mailbox_agent.sequencer;
    m_mailbox_agent.monitor.started_port.connect(mailbox_judge.started_imp);
    m_mailbox_agent.monitor.finished_port.connect(mailbox_judge.finished_imp);
    m_mailbox_agent.monitor.finished_port.connect(mailbox_cover.analysis_export);
    mailbox_judge.reset_port.connect(mailbox_cover.reset_imp);
  endfunction

  local function void connect_remote();
    m_remote_agent.bus_sequencer = m_rdi_agent.sequencer;
    remote_adapter.packet_port.connect(m_remote_agent.packet_imp);
    remote_adapter.packet_port.connect(link_checker.packet_imp);
    remote_adapter.messages = m_remote_agent.sequencer;
    remote_adapter.link_checker = link_checker;
    remote_adapter.limit_exit_delay(cfg.handshake_timeout);
    remote_adapter.phy = m_rdi_agent.sequencer;
    remote_adapter.permission = m_rdi_agent.driver.permission;
  endfunction
endclass
