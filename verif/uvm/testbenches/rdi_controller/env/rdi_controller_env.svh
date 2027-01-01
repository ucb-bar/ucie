class rdi_controller_env extends uvm_env;
  rdi_config m_rdi_agent_cfg;
  sideband_config m_remote_agent_cfg;
  sideband_queue_config queue_cfg;
  rdi_agent m_rdi_agent;
  sideband_agent m_remote_agent;
  rdi_message_checker message_checker;
  link_training_model training;
  training_order_checker training_order;
  mainband_gate_model gates;
  sideband_queue_model queue;
  lane_traffic_model lane;
  refused_packet_checker refusals;
  timeout_report_checker timeouts;
  phy_moment_collector moments;
  request_outcome_checker outcomes;
  phy_report_checker reports;
  linkerror_cause_checker causes;
  rdi_judge_watch judge_guard;

  // Coverage of the agents includes much that this block has no pins for.
  // It is disabled, and the applicable parts are created here
  layer_state_coverage state_coverage;
  layer_handshake_coverage handshake_coverage;
  rdi_exchange_coverage exchange_coverage;
  rdi_controller_rule_coverage rule_coverage;

  localparam realtime CLOCK_PERIOD = 1ns;

  // Far longer than any Adapter in this testbench needs to provide its clock
  localparam int unsigned ACTIVE_LIMIT = HANDSHAKE_TIMEOUT / 4;

  `uvm_component_utils(rdi_controller_env)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_config_db #(layer_config)::set(this, "m_rdi_agent", "cfg", m_rdi_agent_cfg);
    uvm_config_db #(sideband_config)::set(this, "m_remote_agent", "cfg", m_remote_agent_cfg);
    m_rdi_agent = rdi_agent::type_id::create("m_rdi_agent", this);
    m_remote_agent = sideband_agent::type_id::create("m_remote_agent", this);
    message_checker =
        taken_message_checker::type_id::create("message_checker", this);
    message_checker.checks_linkerror_request = 1;
    message_checker.hears_of_leaving = 1;
    message_checker.clock_period = CLOCK_PERIOD;
    message_checker.active_limit = ACTIVE_LIMIT * CLOCK_PERIOD;
    message_checker.pm_watch_time = PM_NAK_FLOOR * CLOCK_PERIOD;
    message_checker.pm_answer_limit = PM_DEADLINE * CLOCK_PERIOD;
    message_checker.pm_retry_time = PM_RETRY_FLOOR * CLOCK_PERIOD;
    training = link_training_model::type_id::create("training", this);
    training.linkerror_minimum = m_rdi_agent_cfg.linkerror_residency;
    training_order =
        training_order_checker::type_id::create("training_order", this);
    gates = mainband_gate_model::type_id::create("gates", this);
    queue = sideband_queue_model::type_id::create("queue", this);
    queue.cfg = queue_cfg;
    lane = lane_traffic_model::type_id::create("lane", this);
    moments = phy_moment_collector::type_id::create("moments", this);
    refusals = refused_packet_checker::type_id::create("refusals", this);
    timeouts = timeout_report_checker::type_id::create("timeouts", this);
    timeouts.clock_period = CLOCK_PERIOD;
    outcomes = request_outcome_checker::type_id::create("outcomes", this);
    outcomes.clock_period = CLOCK_PERIOD;
    reports = phy_report_checker::type_id::create("reports", this);
    causes = linkerror_cause_checker::type_id::create("causes", this);
    judge_guard = rdi_judge_watch::type_id::create("judge_guard", this);
    state_coverage =
        layer_state_coverage::type_id::create("state_coverage", this);
    handshake_coverage =
        layer_handshake_coverage::type_id::create("handshake_coverage", this);
    exchange_coverage =
        rdi_exchange_coverage::type_id::create("exchange_coverage", this);
    rule_coverage =
        rdi_controller_rule_coverage::type_id::create("rule_coverage", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    m_rdi_agent.event_port.connect(message_checker.event_imp);
    m_remote_agent.packet_port.connect(queue.message_imp);
    m_remote_agent.packet_port.connect(message_checker.left_imp);
    queue.given_port.connect(message_checker.message_imp);
    queue.given_port.connect(moments.message_imp);
    m_remote_agent.packet_port.connect(moments.left_imp);
    m_rdi_agent.event_port.connect(moments.event_imp);
    moments.message_port.connect(reports.message_imp);
    moments.message_port.connect(refusals.analysis_export);
    moments.left_port.connect(refusals.left_imp);
    moments.event_port.connect(refusals.event_imp);
    refusals.hears_of_leaving = 1;
    moments.left_port.connect(timeouts.packet_imp);
    moments.message_port.connect(outcomes.message_imp);
    moments.left_port.connect(outcomes.left_imp);
    moments.event_port.connect(outcomes.event_imp);
    outcomes.moments = moments;
    timeouts.moments = moments;
    reports.moments = moments;
    timeouts.link = m_rdi_agent.link;
    training.link = m_rdi_agent.link;
    refusals.link = m_rdi_agent.link;
    training.sideband = m_remote_agent;
    training.queue = queue;
    judge_guard.link = m_rdi_agent.link;
    m_rdi_agent.event_port.connect(judge_guard.event_imp);
    connect_coverage();
  endfunction

  local function void connect_coverage();
    m_rdi_agent.event_port.connect(state_coverage.analysis_export);
    m_rdi_agent.event_port.connect(handshake_coverage.analysis_export);
    moments.event_port.connect(exchange_coverage.event_imp);
    moments.message_port.connect(exchange_coverage.message_imp);
    foreach (m_rdi_agent.monitor.checkers[i])
      m_rdi_agent.monitor.checkers[i].rule_port.connect(rule_coverage.layer_imp);
    m_rdi_agent.m_rdi_monitor.receive_checker.rule_port.connect(
        rule_coverage.receive_imp);
    m_remote_agent.monitor.packet_checker.rule_port.connect(rule_coverage.packet_imp);
    m_remote_agent.monitor.link_checker.rule_port.connect(rule_coverage.link_imp);
    message_checker.rule_port.connect(rule_coverage.message_imp);
    timeouts.rule_port.connect(rule_coverage.timeout_imp);
    outcomes.rule_port.connect(rule_coverage.outcome_imp);
    reports.rule_port.connect(rule_coverage.report_imp);
    causes.rule_port.connect(rule_coverage.cause_imp);
  endfunction
endclass
