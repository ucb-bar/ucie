class logical_phy_env extends uvm_env;
  uvm_analysis_imp_event #(layer_event, logical_phy_env) event_imp;

  logical_phy_config cfg;

  rdi_agent adapter;
  own_adapter adapter_messages;
  rdi_message_checker rdi_messages;
  serial_message_aligner aligned_messages;
  sideband_agent sideband;
  phy_port_agent phy_port;
  phy_model phy;
  remote_link_partner remote;
  data_scoreboard scoreboard;
  valid_error_checker valid_errors;
  framing_error_checker framing_errors;
  taken_request_checker taken_requests;
  early_request_watch early;
  early_data_catcher early_data;
  linkerror_answer_checker linkerror_answers;
  retrain_request_checker retrain_requests;
  broken_message_checker corrupted_messages;
  link_report_checker link_reports;
  width_choice_checker width_choices;
  software_status_checker software_status;
  failure_cause_checker failure_causes;
  failure_reason_checker failure_reasons;
  done_copy_checker done_copies;
  undue_message_checker messages_not_due;
  heard_message_filter heard;
  adapter_edge_watch adapter_edges;
  receiver_ready_checker receivers_ready;
  training_end_checker training_ends;
  test_request_checker test_requests;
  transmit_pattern_checker patterns;
  test_error_planner test_errors;
  test_result_checker test_results;
  tuner_result_checker tuner_results;
  end_request_checker end_requests;
  training_order_checker training_order;
  start_pattern_checker start_pattern;
  linkerror_drain_checker drain;
  linkerror_end_checker linkerror_ends;
  presence_checker presence;
  route_checker routes;
  forwarded_clock_checker forwarded_clock;
  clock_end_checker clock_ends;
  held_clock_checker held_clock;
  held_lane_checker held_lanes;
  exit_answer_checker exit_answers;
  running_clock_checker running_clock;
  idle_data_checker idle_data;
  pause_checker pauses;
  calibration_order_checker order_at_pins;
  calibration_order_checker order_on_wire;
  valid_window_checker valid_window;
  rate_change_watch rate_changes;
  judging_watch judging;
  transmit_lane_checker driven_lanes;
  stuck_lane_watch moving_lanes;
  undefined_answer_checker true_answers;
  reset_time_checker reset_times;
  parameter_checker parameters;
  lane_code_checker lane_codes;
  reversal_checker reversals;
  failed_result_checker failed_results;
  mainband_rate_checker burst_rates;
  retrain_answer_checker retrain_answers;
  tuner_driver tuner;
  software_tuner software;
  software_step_checker software_steps;
  training_retry_checker training_retries;
  training_trigger_checker training_triggers;
  active_request_checker active_requests;
  track_checker track_patterns;
  recalibration_checker recalibrations;
  adjustment_answer_checker adjustment_answers;
  old_request_checker stale_requests;
  receive_drop_checker receive_drops;
  electrical_idle_checker idle_pins;
  control_pin_checker control_pins;

  // Sideband packets that are only forwarded
  forwarding_checker forwarded_up;
  forwarding_checker forwarded_down;
  access_refusal_checker refused_accesses;

  training_path_coverage path_coverage;
  message_fault_coverage fault_coverage;
  link_message_coverage message_coverage;
  sideband_link_coverage packet_gaps;
  sideband_rule_coverage sideband_rules;
  role_order_coverage order_coverage;
  linkspeed_crossing_coverage crossings;
  answer_time_coverage answer_coverage;
  trained_link_coverage link_coverage;
  receiver_noise_coverage noise_coverage;
  comparison_coverage compared;

  // RDI on the remote side and the Adapter above it, which requests Active as
  // soon as the link is trained
  sideband_remote_sequence remote_adapter;

  mainband_channel to_remote;
  mainband_channel from_remote;

  `uvm_component_utils(logical_phy_env)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_config_db #(layer_config)::set(this, "adapter", "cfg", cfg.adapter);
    uvm_config_db #(sideband_config)::set(this, "sideband", "cfg",
                                          cfg.sideband);
    uvm_config_db #(phy_port_cfg)::set(this, "phy_port", "cfg", cfg.phy_port);
    uvm_config_db #(phy_model_config)::set(this, "phy", "cfg", cfg.phy);
    adapter = rdi_agent::type_id::create("adapter", this);
    sideband = sideband_agent::type_id::create("sideband", this);
    phy_port = phy_port_agent::type_id::create("phy_port", this);
    phy = phy_model::type_id::create("phy", this);
    remote = remote_link_partner::type_id::create("remote", this);
    remote.choices = cfg.remote;
    remote_adapter =
        sideband_remote_sequence::type_id::create("remote_adapter");
    remote_adapter.answers_training = 0;
    remote_adapter.adapter =
        sideband_adapter_partner::type_id::create("adapter");
    remote.rdi = remote_rdi_partner::type_id::create("rdi");
    remote_adapter.rdi = remote.rdi;
    remote.adapter = remote_adapter.adapter;
    adapter_messages = own_adapter::type_id::create("adapter_messages", this);
    adapter_messages.cfg = cfg.adapter_messages;
    build_rdi_messages();
    scoreboard = data_scoreboard::type_id::create("scoreboard", this);
    valid_errors = valid_error_checker::type_id::create("valid_errors", this);
    corrupted_messages =
        broken_message_checker::type_id::create("corrupted_messages", this);
    linkerror_answers =
        linkerror_answer_checker::type_id::create("linkerror_answers", this);
    retrain_requests =
        retrain_request_checker::type_id::create("retrain_requests", this);
    taken_requests =
        taken_request_checker::type_id::create("taken_requests", this);
    framing_errors =
        framing_error_checker::type_id::create("framing_errors", this);
    framing_errors.valid_errors = valid_errors;
    framing_errors.word_bytes = cfg.adapter.data_bytes;
    framing_errors.retrain_limit =
        cfg.state_timeout * logical_phy_config::CLOCK_PERIOD / 4;
    link_reports = link_report_checker::type_id::create("link_reports", this);
    link_reports.status = remote.status;
    width_choices =
        width_choice_checker::type_id::create("width_choices", this);
    width_choices.status = remote.status;
    width_choices.target_width = cfg.target_width;
    receivers_ready =
        receiver_ready_checker::type_id::create("receivers_ready", this);
    receivers_ready.status = remote.status;
    forwarded_up = forwarding_checker::type_id::create("forwarded_up", this);
    forwarded_up.direction = SidebandDirectionFromRemote;
    refused_accesses =
        access_refusal_checker::type_id::create("refused_accesses", this);
    forwarded_up.refusals = refused_accesses;
    forwarded_down =
        forwarding_checker::type_id::create("forwarded_down", this);
    forwarded_down.direction = SidebandDirectionToRemote;
    refused_accesses.sent = forwarded_down;
    training_ends =
        training_end_checker::type_id::create("training_ends", this);
    training_ends.may_fail_trainings = cfg.may_fail_trainings;
    test_requests =
        test_request_checker::type_id::create("test_requests", this);
    test_requests.cfg = cfg;
    to_remote = mainband_channel::type_id::create("to_remote", this);
    from_remote = mainband_channel::type_id::create("from_remote", this);
    tuner = tuner_driver::type_id::create("tuner", this);
    software = software_tuner::type_id::create("software", this);
    test_requests.software = software;
    test_requests.tuner = tuner;
    software_steps =
        software_step_checker::type_id::create("software_steps", this);
    software_steps.software = software;
    training_retries =
        training_retry_checker::type_id::create("training_retries", this);
    training_retries.status = remote.status;
    training_triggers =
        training_trigger_checker::type_id::create("training_triggers", this);
    training_retries.triggers = training_triggers;
    active_requests =
        active_request_checker::type_id::create("active_requests", this);
    build_training_checkers();
    build_recalibration_checkers();
    build_coverage();
    remote.set_time_limits(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD,
                           cfg.reset_minimum() *
                           logical_phy_config::CLOCK_PERIOD);
    set_time_limits(cfg.state_timeout, cfg.state_timeout, cfg.reset_minimum(),
                    cfg.linkerror_minimum());
  endfunction

  // Values of the design's timers in cycles. A test that writes them while the
  // link is up reports the new values here
  function void set_time_limits(int unsigned state, int unsigned handshake,
                                int unsigned reset, int unsigned linkerror);
    realtime state_limit = state * logical_phy_config::CLOCK_PERIOD;
    realtime handshake_limit = handshake * logical_phy_config::CLOCK_PERIOD;
    realtime reset_minimum = reset * logical_phy_config::CLOCK_PERIOD;
    training_ends.residency_limit = state_limit;
    training_ends.handshake_limit = handshake_limit;
    linkerror_answers.residency_limit = state_limit;
    retrain_requests.handshake_limit = handshake_limit;
    software_status.handshake_limit = handshake_limit;
    adapter_edges.handshake_limit = handshake_limit;
    failure_causes.residency_limit = state_limit;
    failure_reasons.residency_limit = state_limit;
    failure_reasons.handshake_limit = handshake_limit;
    exit_answers.handshake_limit = handshake_limit;
    pauses.residency_limit = state_limit;
    recalibrations.handshake_limit = handshake_limit;
    adjustment_answers.handshake_limit = handshake_limit;
    answer_coverage.residency_limit = state_limit;
    reset_times.residency_minimum = reset_minimum;
    training_retries.residency_minimum = reset_minimum;
    training_triggers.residency_minimum = reset_minimum;
    active_requests.residency_limit = state_limit;
    early.residency_limit = state_limit;
    cfg.adapter.linkerror_residency = linkerror;
    cfg.sideband.request_timeout = handshake_limit;
  endfunction

  local function void build_training_checkers();
    patterns = transmit_pattern_checker::type_id::create("patterns", this);
    patterns.status = remote.status;
    end_requests =
        end_request_checker::type_id::create("end_requests", this);
    test_results = test_result_checker::type_id::create("test_results", this);
    test_results.status = remote.status;
    test_results.choices = cfg.remote;
    test_results.phy = cfg.phy;
    test_errors = test_error_planner::type_id::create("test_errors", this);
    test_errors.status = remote.status;
    test_errors.spoiled_percent = cfg.spoiled_tests_percent;
    test_errors.masked_lanes = cfg.masked_lanes;
    test_results.tests = test_errors;
    test_errors.phy = cfg.phy;
    test_results.masked_lanes = cfg.masked_lanes;
    tuner_results =
        tuner_result_checker::type_id::create("tuner_results", this);
    tuner_results.status = remote.status;
    tuner_results.wires = test_results;
    start_pattern =
        start_pattern_checker::type_id::create("start_pattern", this);
    drain = linkerror_drain_checker::type_id::create("drain", this);
    linkerror_ends =
        linkerror_end_checker::type_id::create("linkerror_ends", this);
    presence = presence_checker::type_id::create("presence", this);
    routes = route_checker::type_id::create("routes", this);
    early = early_request_watch::type_id::create("early", this);
    routes.to_remote = forwarded_down;
    early_data = early_data_catcher::type_id::create("early_data");
    early_data.early = early;

    // Must precede the catcher for an injected fault, which would otherwise
    // accept the known deviation as the fault and end the run before the fault
    // occurs
    uvm_report_cb::add(null, early_data, UVM_PREPEND);
    forwarded_up.routes = routes;
    forwarded_up.remote = remote.status;
    forwarded_down.routes = routes;
    corrupted_messages.routes = routes;
    corrupted_messages.early = early;
    taken_requests.early = early;
    routes.early = early;
    forwarded_up.early = early;
    forwarded_down.early = early;
    taken_requests.routes = routes;
    adapter_edges = adapter_edge_watch::type_id::create("adapter_edges", this);
    taken_requests.adapter_edges = adapter_edges;
    corrupted_messages.adapter_edges = adapter_edges;
    training_order =
        training_order_checker::type_id::create("training_order", this);
    forwarded_clock =
        forwarded_clock_checker::type_id::create("forwarded_clock", this);
    forwarded_clock.status = remote.status;
    judging = judging_watch::type_id::create("judging", this);
    judging.status = remote.status;
    rate_changes = rate_change_watch::type_id::create("rate_changes", this);
    forwarded_clock.rate_changes = rate_changes;
    held_clock = held_clock_checker::type_id::create("held_clock", this);
    held_clock.status = remote.status;
    held_clock.phy = cfg.phy;
    held_clock.clock = forwarded_clock;
    clock_ends = clock_end_checker::type_id::create("clock_ends", this);
    clock_ends.clock = forwarded_clock;
    held_lanes = held_lane_checker::type_id::create("held_lanes", this);
    held_lanes.status = remote.status;
    software_status =
        software_status_checker::type_id::create("software_status", this);
    software_status.status = remote.status;
    software_status.target_width = cfg.target_width;
    software_status.wires = to_remote.faults;
    failure_causes =
        failure_cause_checker::type_id::create("failure_causes", this);
    failure_reasons =
        failure_reason_checker::type_id::create("failure_reasons", this);
    failure_reasons.choices = cfg.remote;
    failure_reasons.adapter_edges = adapter_edges;
    done_copies = done_copy_checker::type_id::create("done_copies", this);
    heard = heard_message_filter::type_id::create("heard", this);
    failure_reasons.done_copies = done_copies;
    messages_not_due =
        undue_message_checker::type_id::create("messages_not_due", this);
    messages_not_due.routes = routes;
    failure_reasons.messages_not_due = messages_not_due;
    training_retries.failure_reasons = failure_reasons;
    training_retries.adapter_edges = adapter_edges;
    failure_reasons.status = remote.status;
    exit_answers = exit_answer_checker::type_id::create("exit_answers", this);
    exit_answers.software_status = software_status;
    idle_data = idle_data_checker::type_id::create("idle_data", this);
    idle_data.status = remote.status;
    pauses = pause_checker::type_id::create("pauses", this);
    running_clock = running_clock_checker::type_id::create("running_clock",
                                                           this);
    running_clock.status = remote.status;
    order_at_pins =
        calibration_order_checker::type_id::create("order_at_pins", this);
    order_on_wire =
        calibration_order_checker::type_id::create("order_on_wire", this);
    order_at_pins.status = remote.status;
    order_on_wire.status = remote.status;
    order_on_wire.is_on_wire = 1;
    valid_window = valid_window_checker::type_id::create("valid_window", this);
    driven_lanes = transmit_lane_checker::type_id::create("driven_lanes", this);
    driven_lanes.status = remote.status;
    moving_lanes = stuck_lane_watch::type_id::create("moving_lanes", this);
    moving_lanes.status = remote.status;
    true_answers = undefined_answer_checker::type_id::create("true_answers",
                                                             this);
    reset_times = reset_time_checker::type_id::create("reset_times", this);
    parameters = parameter_checker::type_id::create("parameters", this);
    parameters.local_side = cfg.local_parameters();
    failed_results =
        failed_result_checker::type_id::create("failed_results", this);
    reversals = reversal_checker::type_id::create("reversals", this);
    reversals.status = remote.status;
    lane_codes = lane_code_checker::type_id::create("lane_codes", this);
    width_choices.lane_codes = lane_codes;
    lane_codes.status = remote.status;
    lane_codes.target_width = cfg.target_width;
    burst_rates = mainband_rate_checker::type_id::create("burst_rates", this);
    burst_rates.status = remote.status;
    retrain_answers =
        retrain_answer_checker::type_id::create("retrain_answers", this);
  endfunction

  local function void build_recalibration_checkers();
    track_patterns = track_checker::type_id::create("track_patterns", this);
    track_patterns.status = remote.status;
    recalibrations =
        recalibration_checker::type_id::create("recalibrations", this);
    recalibrations.status = remote.status;
    adjustment_answers =
        adjustment_answer_checker::type_id::create("adjustment_answers", this);
    stale_requests = old_request_checker::type_id::create("stale_requests", this);
    receive_drops =
        receive_drop_checker::type_id::create("receive_drops", this);
    receive_drops.failure_reasons = failure_reasons;
    idle_pins = electrical_idle_checker::type_id::create("idle_pins", this);
    control_pins = control_pin_checker::type_id::create("control_pins", this);
  endfunction

  // Wires and the broken messages exist only after the components below are
  // built
  local function void connect_training_checkers();
    patterns.wires = to_remote.faults;
    patterns.spoiler = remote.messages.spoiler;
    test_results.wires = from_remote.faults;
    test_errors.counted = from_remote.faults.counted;
    test_errors.counted.low_ui_to_end = cfg.phy.end_low_ui;
    test_errors.counted.extra_postamble =
        cfg.remote.extra_postamble_groups * GROUP_UI;
    test_errors.wires = from_remote.faults;
    test_errors.transmitter = remote.transmitter;
    test_errors.receiver = phy.receiver;
    test_results.spoiler = remote.messages.spoiler;
    training_order.spoiler = remote.messages.spoiler;
    corrupted_messages.unexpected_messages.spoiler = remote.messages.spoiler;
    corrupted_messages.power = remote.power;
    training_triggers.corrupted_messages = corrupted_messages;
    rate_changes.spoiler = remote.messages.spoiler;
    adapter.event_port.connect(failure_reasons.event_imp);
    adapter.event_port.connect(linkerror_ends.analysis_export);
    sideband.packet_port.connect(heard.analysis_export);
    heard.status = remote.status;
    heard.spoiler = remote.messages.spoiler;
    heard.messages = remote.messages;
    heard.message_received_port.connect(failure_reasons.analysis_export);
    sideband.packet_port.connect(done_copies.analysis_export);
    sideband.packet_port.connect(messages_not_due.analysis_export);
    judging.spoiler = remote.messages.spoiler;
    judging.power = remote.power;
    judging.training_ends = training_ends;
    lane_codes.spoiler = remote.messages.spoiler;
    reversals.spoiler = remote.messages.spoiler;
    failed_results.spoiler = remote.messages.spoiler;
    retrain_answers.spoiler = remote.messages.spoiler;
    remote.receiver.judged_port.connect(patterns.analysis_export);
    remote.receiver.repair_port.connect(patterns.repair_imp);
    heard.message_received_port.connect(test_errors.analysis_export);
    heard.message_received_port.connect(failure_causes.analysis_export);
    heard.message_received_port.connect(test_results.analysis_export);
    heard.message_received_port.connect(tuner_results.analysis_export);
    heard.message_received_port.connect(training_order.analysis_export);
    sideband.packet_port.connect(start_pattern.analysis_export);
    sideband.packet_port.connect(training_triggers.analysis_export);
    sideband.packet_port.connect(active_requests.analysis_export);
    heard.message_received_port.connect(end_requests.packet_imp);
    sideband.packet_port.connect(routes.analysis_export);
    adapter.packet_port.connect(routes.above_imp);
    adapter.event_port.connect(end_requests.event_imp);
    heard.message_received_port.connect(rate_changes.analysis_export);
    heard.message_received_port.connect(parameters.analysis_export);
    heard.message_received_port.connect(lane_codes.analysis_export);
    sideband.packet_port.connect(idle_pins.analysis_export);
    heard.message_received_port.connect(reversals.analysis_export);
    heard.message_received_port.connect(failed_results.analysis_export);
    remote.receiver.judged_port.connect(reversals.judged_imp);
    heard.message_received_port.connect(retrain_answers.analysis_export);
    to_remote.unspoiled_port.connect(burst_rates.analysis_export);
    to_remote.unspoiled_port.connect(forwarded_clock.analysis_export);
    to_remote.unspoiled_port.connect(held_clock.analysis_export);
    to_remote.unspoiled_port.connect(running_clock.analysis_export);
    heard.message_received_port.connect(running_clock.packet_imp);
    adapter.event_port.connect(running_clock.event_imp);
    phy.transmit_monitor.word_port.connect(order_at_pins.analysis_export);
    to_remote.unspoiled_port.connect(order_on_wire.analysis_export);
    heard.message_received_port.connect(order_at_pins.packet_imp);
    heard.message_received_port.connect(order_on_wire.packet_imp);
    phy.transmit_monitor.word_port.connect(valid_window.analysis_export);
    to_remote.unspoiled_port.connect(valid_window.wire_imp);
    heard.message_received_port.connect(valid_window.packet_imp);
    adapter.event_port.connect(valid_window.event_imp);
    heard.message_received_port.connect(forwarded_clock.packet_imp);
    to_remote.unspoiled_port.connect(held_lanes.analysis_export);
    to_remote.unspoiled_port.connect(idle_data.analysis_export);
    remote.state_port.connect(held_lanes.state_imp);
    adapter.event_port.connect(held_lanes.event_imp);
    heard.message_received_port.connect(held_lanes.packet_imp);
    adapter.event_port.connect(exit_answers.event_imp);
    heard.message_received_port.connect(exit_answers.analysis_export);
    remote.state_port.connect(held_clock.state_imp);
    adapter.event_port.connect(held_clock.event_imp);
    adapter.event_port.connect(forwarded_clock.event_imp);
    heard.message_received_port.connect(held_clock.packet_imp);
    to_remote.unspoiled_port.connect(driven_lanes.analysis_export);
    to_remote.unspoiled_port.connect(moving_lanes.analysis_export);
    heard.message_received_port.connect(driven_lanes.packet_imp);
    to_remote.unspoiled_port.connect(track_patterns.analysis_export);
    heard.message_received_port.connect(track_patterns.packet_imp);
    adapter.event_port.connect(track_patterns.event_imp);
    adapter.event_port.connect(driven_lanes.event_imp);
    sideband.packet_port.connect(true_answers.analysis_export);
    adapter.event_port.connect(true_answers.event_imp);
    heard.message_received_port.connect(recalibrations.analysis_export);
    adapter.event_port.connect(recalibrations.event_imp);
    heard.message_received_port.connect(adjustment_answers.analysis_export);
    heard.unheard_port.connect(adjustment_answers.unexpected_message_imp);
    heard.message_received_port.connect(stale_requests.analysis_export);
    adapter.event_port.connect(stale_requests.event_imp);
    adapter.event_port.connect(reset_times.event_imp);
    heard.message_received_port.connect(reset_times.packet_imp);
  endfunction

  local function void build_coverage();
    path_coverage =
        training_path_coverage::type_id::create("path_coverage", this);
    fault_coverage =
        message_fault_coverage::type_id::create("fault_coverage", this);
    message_coverage =
        link_message_coverage::type_id::create("message_coverage", this);
    packet_gaps = sideband_link_coverage::type_id::create("packet_gaps", this);
    packet_gaps.cfg = cfg.sideband;
    sideband_rules =
        sideband_rule_coverage::type_id::create("sideband_rules", this);
    crossings = linkspeed_crossing_coverage::type_id::create("crossings", this);
    order_coverage =
        role_order_coverage::type_id::create("order_coverage", this);
    answer_coverage =
        answer_time_coverage::type_id::create("answer_coverage", this);
    link_coverage =
        trained_link_coverage::type_id::create("link_coverage", this);
    link_coverage.status = remote.status;
    framing_errors.status = remote.status;
    link_coverage.cfg = cfg;
    noise_coverage =
        receiver_noise_coverage::type_id::create("noise_coverage", this);
    noise_coverage.status = remote.status;
    compared = comparison_coverage::type_id::create("compared", this);
    compared.status = remote.status;
    compared.tests = test_errors;
    compared.masked_lanes = cfg.masked_lanes;
  endfunction

  local function void connect_coverage();
    link_coverage.to_remote = to_remote.faults;
    link_coverage.from_remote = from_remote.faults;
    compared.wires = from_remote.faults;
    compared.counted = from_remote.faults.counted;
    heard.message_received_port.connect(compared.analysis_export);
    remote.state_port.connect(path_coverage.analysis_export);
    remote.state_port.connect(link_coverage.analysis_export);
    remote.fault_port.connect(fault_coverage.analysis_export);
    sideband.packet_port.connect(message_coverage.analysis_export);
    sideband.packet_port.connect(packet_gaps.analysis_export);
    sideband.monitor.packet_checker.rule_port.connect(
        sideband_rules.packet_imp);
    sideband.monitor.link_checker.rule_port.connect(sideband_rules.link_imp);
    heard.message_received_port.connect(order_coverage.analysis_export);
    heard.message_received_port.connect(crossings.analysis_export);
    heard.message_received_port.connect(answer_coverage.analysis_export);
    phy.receiver.noise_port.connect(noise_coverage.analysis_export);
  endfunction

  // Time limits of a refused power state come from the spec. For Active the
  // spec defines none, and this value is much longer than any Adapter here
  // needs for its clock
  local function void build_rdi_messages();
    realtime clock_period = logical_phy_config::CLOCK_PERIOD;
    rdi_messages = rdi_message_checker::type_id::create("rdi_messages", this);
    aligned_messages =
        serial_message_aligner::type_id::create("aligned_messages", this);
    rdi_messages.clock_period = clock_period;

    // Response that the design gave directly before LinkError may wait for
    // one message in transmission, at most 160 UI with its data, then for the
    // gap of 32 UI, and takes 64 UI itself. That is 320 ns at 800 MT/s, and the
    // remainder covers the delay inside the design. linkerror_answers detects a
    // late response within that time
    rdi_messages.message_time = 340ns;
    rdi_messages.pm_watch_time = 1us;
    rdi_messages.pm_answer_limit = 2us;
    rdi_messages.active_limit = cfg.state_timeout * clock_period / 4;
    rdi_messages.checks_linkerror_request = cfg.announces_linkerror;
  endfunction

  // Design restarts after its own residency in RESET, which is shortened
  // here. So a header without its data after a reset times out earlier than one
  // of the remote
  local function void shorten_local_silence();
    sideband_config local_side;
    if (!$cast(local_side, cfg.sideband.clone())) `uvm_fatal("test_config", "clone")
    local_side.header_silence_limit = cfg.reset_minimum() *
                               logical_phy_config::CLOCK_PERIOD / 2;
    sideband.monitor.channels[SidebandDirectionToRemote].cfg = local_side;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    shorten_local_silence();
    connect_coverage();
    connect_training_checkers();
    remote.sequencer = sideband.sequencer;
    phy.transmitter.bump_port.connect(to_remote.analysis_export);
    to_remote.far_port.connect(remote.receiver.analysis_export);
    remote.transmitter.bump_port.connect(from_remote.analysis_export);
    from_remote.far_port.connect(phy.receiver.analysis_export);
    from_remote.unspoiled_port.connect(receivers_ready.analysis_export);
    heard.message_received_port.connect(receivers_ready.packet_imp);
    to_remote.far_port.connect(remote.data_monitor.analysis_export);
    adapter_messages.bus.bus_sequencer = adapter.sequencer;
    adapter.packet_port.connect(adapter_messages.bus.packet_imp);
    adapter.event_port.connect(adapter_messages.event_imp);
    adapter.event_port.connect(valid_errors.analysis_export);
    adapter.event_port.connect(training_retries.analysis_export);
    sideband.packet_port.connect(training_retries.wire_imp);
    from_remote.far_port.connect(framing_errors.analysis_export);
    adapter.event_port.connect(framing_errors.event_imp);
    adapter.flit_port.connect(framing_errors.flit_imp);
    heard.message_received_port.connect(framing_errors.packet_imp);
    sideband.packet_port.connect(early.analysis_export);
    sideband.packet_port.connect(taken_requests.analysis_export);
    adapter.event_port.connect(linkerror_answers.event_imp);
    adapter.event_port.connect(retrain_requests.event_imp);
    sideband.packet_port.connect(linkerror_answers.analysis_export);
    sideband.packet_port.connect(retrain_requests.analysis_export);
    sideband.packet_port.connect(corrupted_messages.analysis_export);
    adapter.event_port.connect(link_reports.analysis_export);
    adapter.event_port.connect(width_choices.analysis_export);
    adapter.event_port.connect(software_status.analysis_export);
    sideband.packet_port.connect(software_status.message_imp);
    adapter.event_port.connect(aligned_messages.event_imp);
    sideband.packet_port.connect(aligned_messages.packet_imp);
    aligned_messages.event_port.connect(rdi_messages.event_imp);
    aligned_messages.packet_port.connect(rdi_messages.message_imp);
    remote.state_port.connect(link_reports.state_imp);
    remote.state_port.connect(width_choices.state_imp);
    heard.message_received_port.connect(link_reports.packet_imp);
    heard.message_received_port.connect(width_choices.packet_imp);
    sideband.packet_port.connect(forwarded_up.arriving_imp);
    adapter.packet_port.connect(forwarded_up.leaving_imp);
    adapter.packet_port.connect(forwarded_down.arriving_imp);
    adapter.packet_port.connect(refused_accesses.rdi_imp);
    adapter.packet_port.connect(corrupted_messages.adapter_imp);
    sideband.packet_port.connect(refused_accesses.link_imp);
    sideband.packet_port.connect(forwarded_down.leaving_imp);
    adapter.event_port.connect(event_imp);
    adapter.event_port.connect(training_ends.event_imp);
    heard.message_received_port.connect(training_ends.packet_imp);
    sideband.packet_port.connect(training_ends.wire_imp);
    remote.state_port.connect(training_ends.state_imp);
    heard.message_received_port.connect(test_requests.analysis_export);
    heard.message_received_port.connect(pauses.analysis_export);
    heard.message_received_port.connect(software_steps.analysis_export);
    remote.fault_port.connect(training_ends.fault_imp);
    to_remote.unspoiled_port.connect(training_ends.lanes_imp);
    adapter.flit_port.connect(scoreboard.adapter_imp);
    scoreboard.to_remote.most_early = cfg.adapter.data_bytes;
    remote.data_source.word_port.connect(scoreboard.sent_imp);
    remote.data_monitor.group_port.connect(scoreboard.received_imp);
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) begin
      forwarded_up.remove_remote_die();
      forwarded_down.remove_remote_die();
    end
    if (t.kind != LayerEventStatusChanged || !is_link_down(t.now.pl_state_sts)) return;
    forwarded_up.lose_link();
    forwarded_down.lose_link();
  endfunction

  virtual task run_phase(uvm_phase phase);
    super.run_phase(phase);
    fork
      follow_tests();
    join_none
    remote_adapter.start(sideband.sequencer);
  endtask

  // Local PHY withholds words only in the tests of MBTRAIN. The complete
  // last pattern has been delivered by then
  local task follow_tests();
    forever begin
      bit are_states_unchanged =
          remote.status.state inside {[StateMbTrainValVref:StateMbTrainLinkSpeed]};
      if (cfg.phy.keeps_words && !are_states_unchanged) begin
        int unsigned high_ui = phy.receiver.drop_words();
        remote.transmitter.groups_to_drain = 0;
        if (high_ui != 0 && remote.status.state == StateLinkInit)
          `uvm_error("words_dropped", $sformatf(
              "the testbench is wrong, %0d high UI of Valid were still inside",
              high_ui))
      end
      cfg.phy.keeps_words = are_states_unchanged;
      @(remote.status.state);
    end
  endtask
endclass
