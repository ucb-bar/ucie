// Settings of the Adapter environment
class adapter_env_config extends uvm_object;
  // Protocol Layer above, the PHY below, and the remote behind it
  fdi_config m_fdi_agent_cfg;
  rdi_config m_rdi_agent_cfg;
  sideband_config m_remote_agent_cfg;

  // Register accesses of the Protocol Layer
  sideband_config m_software_agent_cfg;

  // Time after which the Adapter gives up on the remote, plus the tolerance
  // that the spec allows for every timer. 0 means no limit
  realtime exchange_timeout = 8ms;
  realtime handshake_timeout = 8ms;

  // Time that the mailbox waits for the remote's registers
  realtime access_timeout = 8ms;

  // Clocks beyond a timeout, from the clock in which a request has left to the
  // first one that shows the report. One until the design registers that it
  // left, one to start the timer, one to act on its end and one until the
  // report is on the pins. The time until the report is accepted isn't included
  localparam int unsigned TIMER_TO_REPORT_CLOCKS = 4;

  // Time that the remote waits for our answer, whatever our own timers are set
  // to
  realtime answer_limit = 8ms;

  // Time that the Adapter watches its own side before it refuses a PM request,
  // and the time by which the answer is due
  realtime pm_watch_time = 1us;
  realtime pm_answer_limit = 2us;

  // 0 when the reports go to a register block and not to pins. The rules on
  // them then have to be checked by reading registers
  bit has_report_pins = 1;

  // 0 when the design contains its registers
  bit plays_registers;
  bit [23:0] first_block_base;

  // 0 where words may wait inside. In our design a word leaves in the clock in
  // which it arrives, which the spec doesn't require
  bit passes_words_at_once = 1;

  // Clocks that FDI may stay up after RDI entered LinkError. The spec has no
  // time, so this limit is ours
  localparam int unsigned LINKERROR_FOLLOW_CLOCKS = 24;
  int unsigned linkerror_follow_clocks = LINKERROR_FOLLOW_CLOCKS;

  // Adapter closes its receive path before it moves FDI, and a stopped
  // receive clock gives no answer. After a silence of three times the
  // serialization ratio the Adapter treats the clock as stopped. That number is
  // a choice of our design, as the spec has none
  localparam int unsigned SILENCE_CLOCKS = verif_cfg_pkg::RX_QUIET_CLOCKS;

  // Longest time that the receiver may take to close, whatever its clock does.
  // This limit is ours too. It is proven for the gate of our design, which may
  // have to open completely first. Opening and closing take at most three
  // silences and a few clocks each
  localparam int unsigned RECEIVER_WAY_CLOCKS = 3 * SILENCE_CLOCKS + 12;
  localparam int unsigned RECEIVER_SHUT_CLOCKS = 2 * RECEIVER_WAY_CLOCKS;

  // 0 where a model with random delays replaces the design
  bit limits_exit_time = 1;

  // 1 where the exit also waits for the Protocol Layer. The spec has no time
  // for its answers, so the limit grows by the time that they take
  bit waits_for_protocol_layer = 0;

  // Stall and the closing of the receiver, each with a rising and a falling
  // acknowledge
  localparam int unsigned ANSWERS_IN_EXIT = 4;

  // Adapter releases an old stall and requests a stop of the words. Each
  // takes three flops of the transmit clock and one late edge
  localparam int unsigned FOLLOW_TRANSMIT_CLOCKS = 8;

  // No word may leave the receive side after FDI has left. To ensure this, the
  // level that closes it crosses to the receive clock and back. A safe crossing
  // takes three flops there and up to one period until the first edge, so the
  // level is through after one edge more than there are flops. Without a
  // separate clock there is no crossing
  localparam int unsigned CROSSING_FLOPS = 3;
  localparam int unsigned FOLLOW_RECEIVE_CLOCKS = CROSSING_FLOPS + 1;
  int unsigned receive_trip_clocks = 0;

  // Receiver that opens while both dies agree on the exit opens completely
  // before it closes. The request to open its gate and the request to close it
  // cross to the receive clock, and the echo of each crosses back to the
  // control clock. Each of the four may miss one edge of its destination clock.
  // Only a run with late edges allows clocks for them
  localparam int unsigned CROSSINGS_TO_RECEIVE = 2;
  localparam int unsigned CROSSINGS_TO_CONTROL = 2;
  int unsigned late_edge_clocks = 0;

  // Event this shortly before a reset of the controller may be lost. It
  // takes one flop at the pins, three to another clock with one late edge, and
  // one in the register
  localparam int unsigned RESET_RACE_CLOCKS = 6;

  // Flops between a pin and the decision that depends on it, and from there to
  // the pins of the other side. All of them are on the control clock, so the
  // data clocks don't matter. A build with more stages sets them here
  int unsigned stages_in = 1;
  int unsigned stages_out = 1;

  // Clocks that pl_phyinrecenter of FDI may lag behind that of RDI beyond these
  // stages. This limit is ours as well
  int unsigned training_follow_extra = 0;

  // Clocks after which a PM refusal is due in Retrain. The spec has no
  // time for it, so this is only a guard, far below the watch time in Active
  int unsigned at_once_clocks = 8;

  // Known limit of the design. It treats a PM request that arrives in the last
  // clock of Retrain like one in Active, and refuses it later than the spec
  // allows. Has to be 0 once the design is corrected
  bit excuses_late_refusal = 1;

  // Data clocks of this run, and whether the remote's clock stops
  data_clock_plan data_clocks;
  bit parks_receive_clock;

  // Set when a run stops in the middle. Open obligations of the link are no
  // error then
  bit was_cut_short;

  // Set by a test in which the remote sends completions that match no request.
  // In every other test such a completion counts as the answer, and the test
  // fails
  bit remote_breaks_answers;

  // For limits that only count while the transmit clock runs
  virtual clock_reset_if clock_reset_vif;

  // Tolerance of a time that is measured from outside
  realtime clock_period = 1ns;

  localparam int unsigned SILENT_PERCENT = 30;
  localparam int unsigned UNUSED_CREDIT_PERCENT = 30;
  localparam real TIMER_TOLERANCE = 1.5;
  localparam int unsigned REACTION_CLOCKS = 100;
  localparam realtime NEVER = 1000s;

  `uvm_object_utils(adapter_env_config)

  function new(string name = "");
    super.new(name);
    m_fdi_agent_cfg = fdi_config::type_id::create("fdi");
    m_rdi_agent_cfg = rdi_config::type_id::create("rdi");
    m_fdi_agent_cfg.data_bytes = verif_cfg_pkg::N_BYTES;
    m_fdi_agent_cfg.config_width = verif_cfg_pkg::NC;
    m_rdi_agent_cfg.data_bytes = verif_cfg_pkg::N_BYTES;
    m_rdi_agent_cfg.config_width = verif_cfg_pkg::NC;
    m_rdi_agent_cfg.role = LayerRoleLower;
    m_remote_agent_cfg = sideband_config::type_id::create("remote");
    data_clocks = data_clock_plan::type_id::create("data_clocks");
    m_software_agent_cfg = sideband_config::type_id::create("software");
    m_software_agent_cfg.has_link_credits = 0;
    m_software_agent_cfg.access_location = SidebandLocationFdi;
    m_software_agent_cfg.unused_credit_percent = UNUSED_CREDIT_PERCENT;
  endfunction

  // Drivers send broken requests, and the monitors leave the check to the
  // scoreboard
  function void allow_broken_requests();
    m_remote_agent_cfg.error_injection_enabled = 1;
    m_software_agent_cfg.error_injection_enabled = 1;
    m_fdi_agent_cfg.sends_broken_requests = 1;
    m_rdi_agent_cfg.sends_broken_requests = 1;
  endfunction

  // Answers around the timeout arrive in time, late, or in the same clock
  function void vary_remote_registers();
    int unsigned timeout = int'(access_timeout / clock_period);
    randcase
      1: ;
      1: m_remote_agent_cfg.access_delay.set_range(timeout / 2, timeout * 2);
      1: m_remote_agent_cfg.silent_percent = SILENT_PERCENT;
    endcase
  endfunction

  // State behind a decision may change before the pin shows the decision
  function int unsigned crossing_clocks();
    return stages_in + stages_out;
  endfunction

  function int unsigned get_linkerror_limit();
    if (!waits_for_protocol_layer) return linkerror_follow_clocks;
    return linkerror_follow_clocks +
           ANSWERS_IN_EXIT * m_fdi_agent_cfg.acknowledge_delay.maximum;
  endfunction

  function int unsigned stopped_clock_clocks();
    return SILENCE_CLOCKS;
  endfunction

  static function int unsigned trip_clocks(realtime receive_period,
                                            realtime clock_period);
    return $rtoi($ceil(FOLLOW_RECEIVE_CLOCKS * receive_period / clock_period));
  endfunction

  static function int unsigned missed_edge_clocks(realtime receive_period,
                                                   realtime clock_period);
    return $rtoi($ceil((CROSSINGS_TO_RECEIVE * receive_period +
                        CROSSINGS_TO_CONTROL * clock_period) / clock_period));
  endfunction

  static function int unsigned follow_clocks(realtime transmit_period,
                                              realtime clock_period);
    return LINKERROR_FOLLOW_CLOCKS +
           $rtoi($ceil(FOLLOW_TRANSMIT_CLOCKS * transmit_period /
                       clock_period));
  endfunction

  // Header takes two clocks on a bus of 32 bits. On a narrow bus the design
  // detects a bad packet by its header before the monitor has its data, and a
  // request leaves that much later than it starts
  function realtime narrow_bus_time();
    return (HEADER_BITS / verif_cfg_pkg::NC - 2) * clock_period;
  endfunction

  function realtime crossing_time();
    return crossing_clocks() * clock_period;
  endfunction

  // "The advertised credits are design parameters"
  function void set_config_credits(int unsigned credits);
    m_fdi_agent_cfg.upper_config_credits = credits;
    m_fdi_agent_cfg.lower_config_credits = credits;
    m_rdi_agent_cfg.upper_config_credits = credits;
    m_rdi_agent_cfg.lower_config_credits = credits;
  endfunction

  function void set_timeouts(int unsigned clocks);
    exchange_timeout = clocks * clock_period;
    handshake_timeout = clocks * clock_period;
    access_timeout = clocks * clock_period;
  endfunction

  // Effect of an event takes some clocks to reach the pins
  function realtime reaction_time();
    return REACTION_CLOCKS * clock_period;
  endfunction

  // "-0%/+50%". For a time of a few clocks this leaves no room for the delay
  // through the design, which is the same for every time
  function realtime latest(realtime timeout);
    realtime with_way_out = timeout + narrow_bus_time() +
                            TIMER_TO_REPORT_CLOCKS * clock_period;
    if (timeout == 0) return NEVER;
    return timeout * TIMER_TOLERANCE > with_way_out
               ? timeout * TIMER_TOLERANCE : with_way_out;
  endfunction

  // Testbench may observe the start of a wait one clock after the design
  function realtime earliest(realtime timeout);
    return timeout == 0 ? NEVER : timeout - clock_period;
  endfunction
endclass
