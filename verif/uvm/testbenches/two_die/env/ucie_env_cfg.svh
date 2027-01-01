// All settings of a run, which tests set from the command line
class ucie_env_cfg extends uvm_object;
  rate_e     rate     = Rate4;
  clk_mode_e clk_mode = ClkModeRunning;

  // Remote may request a running clock although the local die requests a
  // gated one, so the clock mode of each die can be set separately
  bit    keeps_running [NUM_DIES];
  string phy = "chisel";

  // Number of clock words that each die sends after a burst when the clock is
  // gated
  int unsigned postamble_words [NUM_DIES] = '{default: 8};

  // Longest pause of each die's software before a write, once training runs. A
  // slow die receives the messages of the next step while it is still in the
  // current one.
  int unsigned sw_rest_ns [NUM_DIES] = '{default: 0};

  // Skips the check of the clock and Track Lanes, as the generated software
  // does. A run that needs this setting shows a problem.
  bit          bypass_repairclk = 0;

  // Chip clock of each die. The two may differ, and a slow one may not keep up
  // with the words that arrive over the link.
  real         chip_clk_mhz [NUM_DIES] = '{default: 500.0};

  // Deviation of the reference that both dies share
  int          ref_ppm = 0;

  // Longest time of a whole run. The longest runs contain two stays of the
  // spec's length and a training after them.
  realtime     run_limit = 30ms;

  // Time for which the test of a long stay in ACTIVE keeps the link in this
  // state
  realtime     active_time = 500us;

  // Number of requests that each die may have pending on the link at once
  int unsigned outstanding = 8;

  // Clock phase for the first steps at 4 GT/s, before any training. Beyond the
  // end of the delay line the coarse phase continues the range.
  int unsigned init_phase_taps = 25;

  // Software keeps the clock between these taps at the link's rate, if the
  // second one is set. This shows the effect of a narrower range for software
  int unsigned phase_from = 0;
  int unsigned phase_to   = 0;

  // Clear for the ideal PHY only. Its clock is always centered and no register
  // moves it, so a sweep passes everywhere and finds no edge.
  bit          clock_can_move   = 1;

  // Software keeps the phase that it set before the first training
  bit          fixed_phase;

  // With a gated clock, software trains at 4 GT/s first, only to find the phase
  // that the first steps need. If clear, these steps use the value above, which
  // is correct for the behavioral models and unknown on a chip.
  bit          find_first_phase = 1;

  // Number of start phases to try, spread over one UI, and the time limit for
  // each to reach the sweep
  int unsigned start_phases    = 4;
  realtime     first_try_limit = 100us;

  // Edge on which the clock gate opens, which moves a gated clock by whole
  // cycles relative to the data
  bit          clk_edge_sel    = 1;

  // The same for the trained rate, where the value enters the rate table
  // untested
  bit          table_edge_sel  = 1;

  // Restarts the sender's dividers in reset, before the link trains again. If
  // clear, the run shows the state after a phase sweep.
  bit          restart_dividers = 1;

  // Software restarts the credits of the stream engines after each controller
  // reset. Clear in the tests that show the effect of a missing restart.
  bit          fresh_credits    = 1;

  // Number of tests at one phase with a gated clock. Near some phases the first
  // pulse of the gate varies each time it opens, so a single pass isn't
  // sufficient.
  int unsigned gated_tests     = 3;

  // Number of whole UI by which the data, Valid and Track follow the clock
  int unsigned tx_ui_delay     = 0;

  // Dies whose software forces them to the lower 8 Lanes
  bit          narrow [NUM_DIES] = '{default: 0};

  // Dies whose software sets a target width of 8 Lanes for its link
  bit          target_x8 [NUM_DIES] = '{default: 0};

  // Dies whose software sets a target width above the width of the link
  bit          target_too_wide [NUM_DIES] = '{default: 0};

  // Both dies agree in training that a receiver may request an adjustment of
  // the far transmitter during a recalibration
  bit          tx_adjust       = 0;

  // Software requests the clock phase that only 24 and 32 GT/s use
  bit          asks_quadrature = 0;

  // Cases of taking the link down that are run, in this order, or all if
  // empty
  string       down_case       = "";

  // How the link comes back. It is "alone" once no request keeps it down, with
  // a new "start" by software, or either at random if empty
  string       down_return     = "";

  // Receiver reference to start from, in steps of 1/256 of the supply counted
  // down from it, so a higher code is a lower level. This value is the middle
  // of the swing of a terminated Lane, as each rate starts terminated.
  int unsigned vref_code       = 192;

  // Steps of the other sweeps of the full training, in codes and in taps
  int unsigned vref_step     = 16;
  int unsigned rx_delay_step = 8;

  // Adds a random delay to each data Lane at its driver, up to this many taps,
  // so that deskew has an offset to correct
  int unsigned lane_skew_taps  = 0;

  // Distance between the points of a phase sweep. A long simulation can start
  // with a coarse sweep, since the edges are located more precisely afterwards.
  int unsigned phase_step_taps = 2;

  // Step for the search of the edges after a coarse sweep
  int unsigned fine_step_taps  = 2;

  // Software sweeps the clock in the optional steps of a training as well
  bit sweeps_each_step;
  bit quick_sweep = 0;

  // Minimum stay in LinkError, in cycles of the 800 MHz clock. The spec
  // requires 16 ms. This value is 10 us, which is still far longer than a
  // sideband message.
  int unsigned link_error_cycles = 8000;

  // Minimum stay in RESET, in the same cycles, in place of the 4 ms of the
  // spec. A die also discards half a packet after half of this time without a
  // clock, so the value has to be well above the gap between a header and its
  // data.
  int unsigned reset_cycles = 800;

  // The same for a single die, or 0 for the common value
  int unsigned own_reset_cycles [NUM_DIES] = '{default: 0};

  // Cycles of the 800 MHz clock until a die stops waiting for its remote once
  // the link is up, or 0 for the 8 ms of the spec
  int unsigned short_timeout = 0;

  // The same for each die's wait for the other Adapter, from the start on. A
  // negative value keeps the 8 ms of the spec, and 0 disables the timeout.
  int          adapter_timeout [NUM_DIES] = '{default: -1};

  // Longest wait of an answer behind other sideband traffic in a die, which is
  // three messages of 64 bits
  realtime     sb_queue_time = 240ns;

  // Errors on a Lane that each die's software tolerates in a passing test
  int unsigned lane_errors [NUM_DIES] = '{default: 0};

  // The testbench requests aggregate comparison in place of this die
  bit          aggregate   [NUM_DIES];

  // Request of each die for a test run by software, in place of the values
  // defined for the state
  debug_test_t debug_test [NUM_DIES];

  // Longest time of a die in a training state, and its wait for an answer,
  // matching its registers
  realtime     state_time    = 8ms;

  // Longest time for one access through the mailbox, and the method of waiting
  // for it, or all methods if empty
  realtime access_limit = 20us;
  string   polling      = "";

  // Part to run of a test with several parts, or all of them if empty
  string       part          = "";

  // Kind of settings for tests in bursts, or a mix if empty
  string burst_kind  = "";
  int    burst_ui    = 0;
  int    burst_idle  = -1;
  int    burst_postamble;
  int    burst_times = 0;

  // Controller loses its count of consecutive iterations over an idle time
  // of 1 to 3 UI. Separate list entries show this, and the randomized bursts
  // avoid it.
  bit          knows_short_idle = 1;

  // Spec doesn't define the level at which a remote parks its clock between
  // the bursts of one pattern. The clock parks low there, or alternates between
  // high and low if this is set.
  bit          high_in_gaps;

  // Ahead of a high park the clock has one more rising edge after the whole
  // postamble. That is one cycle more than the spec defines, so only a test of
  // this case sets it.
  bit          extra_in_gaps;

  // Error in every pattern of such a test. It is "last_word" for one UI in
  // the last whole word, "gap" for Valid lost for 8 UI near the end, or
  // "last_gap" for the same at the end of the last whole word. With "noise"
  // Valid is correct at most in the last frames.
  string       spoil         = "";

  // One wrong UI in this many, with the MBINIT pattern and the wires that it
  // applies to
  int          wrong_every   = 0;

  // Alternatively a Lane of the clock test is dead except for this many whole
  // iterations
  int    good_run = 0;
  string wrong_in = "";
  string wrong_on = "";

  // Valid is undriven after its first pattern, until the next state or until
  // the next pattern. If empty the die drives it.
  string       loose_valid   = "";

  // Error injection. The Valid wire from die A is cut, so training has to end
  // in an error, and the link must not come up.
  bit          cut_valid       = 0;

  // Alternatively the wire is cut only while the link checks a speed above this
  // one
  rate_e       step_down_to    = Rate4;

  // Separate time limits for training and for traffic
  realtime train_limit   = 400us;
  realtime traffic_limit = 50us;

  // Set once a test contains the requested part. A misspelled name would run
  // nothing and pass.
  bit          part_known;

  virtual clock_if    clock_vif [NUM_DIES];
  virtual irq_if      irq_vif   [NUM_DIES];
  virtual progress_if progress_vif;

  // Queue in which each die's received words cross to its chip clock
  virtual rx_queue_if  rx_queue_vif  [NUM_DIES];
  virtual phy_words_if phy_words_vif [NUM_DIES];
  virtual first_ui_if  first_ui_vif  [NUM_DIES];
  virtual phy_log_if   phy_log_vif   [NUM_DIES];
  phy_port_cfg         phy_port      [NUM_DIES];
  tl_agent_cfg         register_cfg  [NUM_DIES];
  tl_agent_cfg         request_cfg   [NUM_DIES];
  tl_agent_cfg         memory_cfg    [NUM_DIES];
  link_agent_cfg       link_cfg      [NUM_DIES];
  train_log            log           [NUM_DIES];

  `uvm_object_utils(ucie_env_cfg)

  function new(string name = "");
    super.new(name);
  endfunction

  function bit wants_only(string name);
    part_known |= part == name;
    return part == name;
  endfunction

  // Part also runs if no name is given
  function bit wants(string name);
    return wants_only(name) || part == "";
  endfunction

  // Digital models accept any reference, so a sweep of it has no result
  function bit phy_has_reference();
    return phy inside {"eye", "circuit"};
  endfunction

  // Analog Lanes are read back as levels, which don't separate a floating Lane
  // from a driven one
  function bit shows_released_lanes();
    return phy inside {"chisel", "none"};
  endfunction

  // Returns the clock mode that a die has to use, as requested by its remote
  function clk_mode_e clock_of(int die);
    return keeps_running[die] ? ClkModeRunning : clk_mode;
  endfunction

  // Returns the UCIe rate that is closest to a measured one
  static function int nearest_rate(real gts);
    for (int rate_index = Rate32; rate_index > Rate4; rate_index--)
      if (gts > (rate_gts(rate_e'(rate_index)) + rate_gts(rate_e'(rate_index - 1))) / 2.0)
        return rate_gts(rate_e'(rate_index));
    return rate_gts(Rate4);
  endfunction

  // PLL shifts its phase occasionally, so a UI measured over a few edges is
  // too inaccurate to count hundreds of UI. The nominal value of the rate is
  // exact.
  static function real exact_ui_ps(realtime measured);
    return 1000.0 / nearest_rate(1000.0 / (measured / 1ps));
  endfunction

  function int unsigned reset_cycles_of(int die);
    return own_reset_cycles[die] == 0 ? reset_cycles : own_reset_cycles[die];
  endfunction

  static function string die_name(int die);
    return die == 0 ? "die_a" : "die_b";
  endfunction
endclass
