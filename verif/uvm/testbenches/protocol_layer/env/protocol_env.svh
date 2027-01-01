// Protocol Layer between a legal Adapter and a user
class protocol_env extends uvm_env;
  protocol_env_config cfg;

  fdi_agent m_fdi_agent;
  protocol_user_agent m_protocol_user_agent;
  protocol_virtual_sequencer virtual_sequencer;

  protocol_monitor monitor;
  protocol_request_checker request_checker;
  protocol_error_checker error_checker;
  protocol_handshake_checker handshake_checker;
  protocol_report_checker report_checker;
  protocol_offer_checker offer_checker;
  protocol_reset_checker reset_checker;
  protocol_word_scoreboard word_scoreboard;
  protocol_scene_watcher scenes;
  rule_id_coverage rule_coverage;
  protocol_link_coverage link_coverage;

  // Only for a design with three clocks
  reset_entry_guard reset_guard;
  training_clock_checker training_checker;

  `uvm_component_utils(protocol_env)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_config_db #(layer_config)::set(this, "m_fdi_agent", "cfg", cfg.m_fdi_agent_cfg);
    uvm_config_db #(protocol_env_config)::set(this, "m_fdi_agent.*", "env_cfg", cfg);
    uvm_config_db #(protocol_user_config)::set(this, "m_protocol_user_agent", "cfg",
                                               cfg.m_protocol_user_agent_cfg);
    m_fdi_agent = fdi_agent::type_id::create("m_fdi_agent", this);
    m_protocol_user_agent = protocol_user_agent::type_id::create("m_protocol_user_agent", this);
    virtual_sequencer = protocol_virtual_sequencer::type_id::create("virtual_sequencer", this);
    virtual_sequencer.cfg = cfg;
    monitor = protocol_monitor::type_id::create("monitor", this);
    monitor.cfg = cfg;
    request_checker =
        protocol_request_checker::type_id::create("request_checker", this);
    request_checker.cfg = cfg;
    error_checker =
        protocol_error_checker::type_id::create("error_checker", this);
    error_checker.cfg = cfg;
    handshake_checker =
        protocol_handshake_checker::type_id::create("handshake_checker", this);
    handshake_checker.cfg = cfg;
    report_checker =
        protocol_report_checker::type_id::create("report_checker", this);
    report_checker.cfg = cfg;
    offer_checker =
        protocol_offer_checker::type_id::create("offer_checker", this);
    offer_checker.cfg = cfg;
    reset_checker =
        protocol_reset_checker::type_id::create("reset_checker", this);
    reset_checker.cfg = cfg;
    word_scoreboard =
        protocol_word_scoreboard::type_id::create("word_scoreboard", this);
    word_scoreboard.cfg = cfg;
    scenes = protocol_scene_watcher::type_id::create("scenes", this);
    scenes.cfg = cfg;
    monitor.watchers = '{request_checker, error_checker, handshake_checker,
                         report_checker, offer_checker, reset_checker,
                         word_scoreboard, scenes};
    if (cfg.has_separate_clocks()) begin
      reset_guard = reset_entry_guard::type_id::create("reset_guard", this);
      reset_guard.cfg = cfg;
      monitor.watchers.push_back(reset_guard);
      training_checker = training_clock_checker::type_id::create(
          "training_checker", this);
      training_checker.cfg = cfg;
      monitor.watchers.push_back(training_checker);
    end
    if (!cfg.has_rule_coverage) return;
    rule_coverage = rule_id_coverage::type_id::create("rule_coverage", this);
    uvm_config_db #(protocol_env_config)::set(this, "link_coverage", "cfg",
                                              cfg);
    link_coverage =
        protocol_link_coverage::type_id::create("link_coverage", this);
    monitor.watchers.push_back(link_coverage);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    m_fdi_agent.packet_port.connect(error_checker.packet_imp);
    virtual_sequencer.fdi_sequencer = m_fdi_agent.sequencer;
    virtual_sequencer.protocol_user_sequencer = m_protocol_user_agent.sequencer;
    virtual_sequencer.permission = m_fdi_agent.driver.permission;
    virtual_sequencer.scenes = scenes;
    virtual_sequencer.error_checker = error_checker;
    if (reset_guard != null) reset_guard.permission = m_fdi_agent.driver.permission;
    if (rule_coverage != null) connect_rule_coverage();
  endfunction

  // Shared checks also cover the Adapter, and the rule table excludes those
  local function void connect_rule_coverage();
    fdi_monitor watcher = m_fdi_agent.m_fdi_monitor;
    foreach (watcher.checkers[i])
      rule_coverage.shared_relay.follow(watcher.checkers[i]);
    rule_coverage.receiver_relay.follow(watcher.receiver_checker);
    rule_coverage.format_relay.follow(watcher.format_checker);
    rule_coverage.request_relay.follow(request_checker);
    rule_coverage.error_relay.follow(error_checker);
    rule_coverage.handshake_relay.follow(handshake_checker);
    rule_coverage.report_relay.follow(report_checker);
    rule_coverage.offer_relay.follow(offer_checker);
    rule_coverage.reset_relay.follow(reset_checker);
    rule_coverage.word_relay.follow(word_scoreboard);
  endfunction
endclass
