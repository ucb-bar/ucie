// Adapter, the remote and the PHY change the RDI state at random. All
// checkers of the testbench are active
class rdi_controller_test extends agent_base_test;
  rdi_controller_env env;
  virtual clock_reset_if clock_reset_vif;
  rdi_config adapter_cfg;
  sideband_config remote_cfg;
  sideband_queue_config queue_cfg;
  sideband_remote_sequence remote;

  protected remote_phy_partner partner;

  // Time limit of the block for a response, in clocks. 0 means no limit
  protected int unsigned handshake_timeout;

  // Adapter makes no further request after this is set
  protected bit adapter_is_done;

  localparam int unsigned ALWAYS_ON_PERCENT = 12;

  // Remote that requested Active waits for NOP and Active of our Adapter, and
  // both must arrive before its timeout
  localparam int unsigned SLOW_REQUEST = HANDSHAKE_TIMEOUT / 3;

  localparam realtime CLOCK_PERIOD = 1ns;
  localparam realtime PM_RESPONSE_LIMIT = 2us;
  localparam realtime DRAIN_TIME = 10us;

  // Percentage of runs in which the Adapter sends its request before the link
  // is reported as present
  localparam int unsigned EARLY_REQUEST_PERCENT = 40;

  // Selects an Adapter that never requests L1 or L2, like ours. The other runs
  // show the behavior of the block with an Adapter that does
  static function bit may_ask_for_sleep();
    return !$test$plusargs("adapter_never_sleeps");
  endfunction

  // Longer than any run
  localparam realtime NEVER = 1s;

  `uvm_component_utils(rdi_controller_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);

    // Delay from the block's output of a response to the wires
    realtime leaving_time;
    sideband_rdi_partner::type_id::set_type_override(
        remote_phy_partner::get_type());
    super.build_phase(phase);
    if (!uvm_config_db #(virtual clock_reset_if)::get(
            this, "", "clock_reset_vif", clock_reset_vif))
      `uvm_fatal("no_interface", "no clock_reset_if named clock_reset_vif")
    adapter_cfg = rdi_config::type_id::create("adapter_cfg");
    queue_cfg = sideband_queue_config::type_id::create("queue_cfg");
    queue_cfg.vary_habits();
    choose_timers();
    leaving_time = queue_cfg.longest_wait() * CLOCK_PERIOD;
    adapter_cfg.has_coverage = 0;
    adapter_cfg.vary_habits();

    // Pulse of one clock on `lp_linkerror` is also a request
    adapter_cfg.linkerror_pulse_percent = $urandom_range(100);

    // Slow Adapter keeps the link in PMNAK long enough for other events
    if ($urandom_range(1)) adapter_cfg.request_delay.set_range(0, SLOW_REQUEST);
    adapter_cfg.holds_clock_request = happens(ALWAYS_ON_PERCENT);
    adapter_cfg.first_request_percent = happens(EARLY_REQUEST_PERCENT) ? 100
                                                                       : 0;
    remote_cfg = sideband_config::type_id::create("remote_cfg");
    remote_cfg.transport = SidebandTransportParallel;
    remote_cfg.delay_unit = CLOCK_PERIOD;
    remote_cfg.has_coverage = 0;
    remote_cfg.sends_reserved_bits = $urandom_range(1);
    remote_cfg.vary_habits();
    remote_cfg.pm_response_delay.set_range(1000, 1800);
    remote_cfg.pm_response_limit = PM_RESPONSE_LIMIT + leaving_time;
    remote_cfg.response_limit = HANDSHAKE_TIMEOUT * CLOCK_PERIOD + leaving_time;
    remote_cfg.request_timeout = handshake_timeout == 0 ?
                                 NEVER : handshake_timeout * CLOCK_PERIOD;

    // Block doesn't generate parity. The module that sends its packets adds
    // it
    remote_cfg.checks_parity = 0;

    // Surrounding PHY drops every packet that the block doesn't accept
    remote_cfg.receiver_drops_refused = 1;
    if ($test$plusargs("error=") && !leaves_fault_out) begin
      timeout_report_checker::type_id::set_type_override(
          faulty_timeout_checker::get_type());
      request_outcome_checker::type_id::set_type_override(
          faulty_outcome_checker::get_type());
      phy_report_checker::type_id::set_type_override(
          faulty_report_checker::get_type());
      if ($test$plusargs("error=keeps_sideband_judge_off"))
        sideband_link_checker::type_id::set_type_override(
            deaf_link_checker::get_type());
    end
    env = rdi_controller_env::type_id::create("env", this);
    env.m_rdi_agent_cfg = adapter_cfg;
    env.m_remote_agent_cfg = remote_cfg;
    env.queue_cfg = queue_cfg;
    remote = sideband_remote_sequence::type_id::create("remote");
    if (!$cast(partner, remote.rdi)) `uvm_fatal("partner", "not replaced")
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.remote = partner;
    env.training.handshake_timeout = handshake_timeout;
  endfunction

  protected task ask_adapter_for(state_request_e goal, bit takes_back = 0);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.takes_back = takes_back;
    change.start(env.m_rdi_agent.sequencer);
  endtask

  // At this point no remote is available to answer an open request
  protected virtual function void note_early_end();
    remote_cfg.was_cut_short = 1;
  endfunction

  // Test may leave the Adapter with another pending request
  protected virtual task finish_adapter();
  endtask

  // Software may set both times as long as the one of LinkError is longer. In
  // LinkError the block still waits for the response to an earlier request
  protected virtual function void choose_timers();
    handshake_timeout = $urandom_range(2 * HANDSHAKE_TIMEOUT,
                                       HANDSHAKE_TIMEOUT);
    adapter_cfg.linkerror_residency =
        handshake_timeout + $urandom_range(HANDSHAKE_TIMEOUT, 1);
  endfunction

  virtual task run_stimulus();
    rdi_random_adapter_sequence adapter =
        rdi_random_adapter_sequence::type_id::create("adapter");
    remote_request_sequence requests =
        remote_request_sequence::type_id::create("requests");
    requests.rdi = remote.rdi;
    requests.link = env.m_rdi_agent.link;
    if (!adapter.randomize()) `uvm_fatal("randomize", "adapter")
    adapter.has_config = 0;

    // Remote refuses each PM request, as neither die supports these states
    adapter.has_power_management = $urandom_range(1) && may_ask_for_sleep();
    adapter.sleep_most = 1000;
    fork
      remote.start(env.m_remote_agent.sequencer);
      requests.start(env.m_remote_agent.sequencer);
    join_none
    adapter.start(env.m_rdi_agent.sequencer);
    finish_adapter();
    adapter_is_done = 1;
    requests.stop();
    #DRAIN_TIME;
  endtask

  protected virtual function bit was_injected();
    faulty_outcome_checker faulty;
    faulty_report_checker faulty_report;
    faulty_timeout_checker faulty_timeout;
    if (!$cast(faulty, env.outcomes) || !$cast(faulty_report, env.reports) ||
        !$cast(faulty_timeout, env.timeouts))
      return super.was_injected();
    return faulty.has_struck() && faulty_report.has_struck() &&
           faulty_timeout.has_struck();
  endfunction
endclass
