// All settings that differ between runs
class logical_phy_config extends uvm_object;
  // Settings of the local software
  rand data_rate_e maximum_rate;
  rand bit [4:0]   voltage_swing;
  rand bit [1:0]   module_id;
  rand bit         requests_running_clock;
  rand bit         requests_quarter_rate;
  rand bit         is_x8;
  rand bit         adjusts_at_runtime;

  // Remote's Receivers are terminated, which software reports to the design
  bit is_remote_terminated;

  // Lanes that the local software selects for use
  lane_map_e target_width = LaneMapAll;

  // Lanes that the local software excludes from each comparison of a pattern
  lane_set_t masked_lanes;

  // Local software accepts the clock regardless of the test result
  bit skips_clock_check;

  bit requests_equalizer;

  bit is_receiver_terminated;

  // Set where a test breaks the link intentionally. Otherwise a failed training
  // is an error, even if the next training succeeds
  bit may_fail_trainings;

  // 0 where a die loses its power or is reset, because no request for LinkError
  // is received then
  bit announces_linkerror = 1;

  // Timers in cycles of 800 MHz. The testbench keeps the ratios of the spec
  rand int unsigned state_timeout;

  // 1 if software wrote 0 to the timers. The number above is then used only by
  // the testbench
  bit has_timers_off;

  localparam int unsigned RESET_SHARE = 2;
  localparam int unsigned TIMEOUT_MOST = 200000;
  localparam int unsigned LINKERROR_FACTOR = 2;
  localparam int unsigned SWING_CODES = 16;
  localparam realtime CLOCK_PERIOD = 1.25ns;

  // Time after the start pattern in which a remote accepts no messages yet
  localparam realtime DEAF_STEP = 700ns;
  localparam int unsigned DEAF_TIMES = 4;

  // Remote responds to a request to leave Active once its data is
  // transmitted, which takes the longest at 4 GT/s
  localparam int unsigned DRAIN_CLOCKS = 80;
  localparam int unsigned RESPONSE_CLOCKS_MOST = 200;

  // Training Setup registers. In a normal run they hold random values,
  // because only the override applies them
  rand pattern_settings test_setup;
  bit                   overrides_tests;

  // This threshold also applies without the override
  bit [15:0]            lane_error_threshold;

  // Percentage of the remote's patterns with single wrong bits that have to be
  // counted
  rand int unsigned     spoiled_tests_percent;

  rand remote_choices   remote;
  rand phy_model_config phy;
  rdi_config            adapter;
  sideband_config       adapter_messages;
  sideband_config       sideband;
  phy_port_cfg          phy_port;

  // Sideband needs this many cycles of RESET to clear the state of an old
  // link
  constraint times_are_legal_c {
    state_timeout inside {[4000:TIMEOUT_MOST]};
  }

  constraint parameters_are_legal_c {
    maximum_rate inside {[DataRate4Gt:DataRate32Gt]};
    voltage_swing inside {[1:SWING_CODES]};
    requests_quarter_rate -> maximum_rate inside {DataRate24Gt, DataRate32Gt};
    spoiled_tests_percent inside {0, PERCENT / 2, PERCENT};
  }

  `uvm_object_utils_begin(logical_phy_config)
    `uvm_field_enum(data_rate_e, maximum_rate, UVM_DEFAULT)
    `uvm_field_int(voltage_swing, UVM_DEFAULT)
    `uvm_field_int(module_id, UVM_DEFAULT)
    `uvm_field_int(requests_running_clock, UVM_DEFAULT)
    `uvm_field_int(requests_quarter_rate, UVM_DEFAULT)
    `uvm_field_int(is_x8, UVM_DEFAULT)
    `uvm_field_int(adjusts_at_runtime, UVM_DEFAULT)
    `uvm_field_int(is_remote_terminated, UVM_DEFAULT)
    `uvm_field_int(state_timeout, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(overrides_tests, UVM_DEFAULT)
    `uvm_field_object(test_setup, UVM_DEFAULT)
    `uvm_field_int(spoiled_tests_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_object(remote, UVM_DEFAULT)
    `uvm_field_object(phy, UVM_DEFAULT)
  `uvm_object_utils_end

  localparam int unsigned CONFIG_CREDITS = 32;
  localparam bit IS_X8_MODULE = verif_cfg_pkg::N_LANES == 8;

  function new(string name = "");
    super.new(name);
    test_setup = pattern_settings::type_id::create("test_setup");
    remote = remote_choices::type_id::create("remote");
    phy = phy_model_config::type_id::create("phy");
    adapter = rdi_config::type_id::create("adapter");
    adapter.data_bytes = verif_cfg_pkg::N_BYTES;
    adapter.config_width = verif_cfg_pkg::NC;
    sideband = sideband_config::type_id::create("sideband");
    adapter_messages = sideband_config::type_id::create("adapter_messages");
    adapter_messages.delay_unit = CLOCK_PERIOD;
    sideband.response_delay.set_range(DRAIN_CLOCKS, RESPONSE_CLOCKS_MOST);

    // Agent would also count the messages of the Adapter, see
    // `link_message_coverage`
    sideband.has_coverage = 0;
    phy_port = phy_port_cfg::type_id::create("phy_port");
    phy_port.answers = 1;
    adapter.has_separate_clocks = 1;

    // pl_stallreq crosses to the data clock and pl_state_sts doesn't, so a
    // stall that started in Active may appear directly after LinkError
    adapter.may_stall_in_linkerror = 1;
    adapter.has_retimer_pins = 0;

    // Credits that this design supports, per direction
    adapter.upper_config_credits = CONFIG_CREDITS;
    adapter.lower_config_credits = CONFIG_CREDITS;
    adapter.clocks_per_microsecond = 800;
  endfunction

  function int unsigned module_lanes();
    return IS_X8_MODULE ? HALF_LANES : DATA_LANES;
  endfunction

  // x8 module offers x8 regardless of the setting of a test
  function bit offers_x8();
    return is_x8 || IS_X8_MODULE;
  endfunction

  function phy_parameters_s local_parameters();
    phy_parameters_s local_side = '0;
    local_side.maximum_rate = maximum_rate;
    local_side.voltage_swing = voltage_swing;
    local_side.module_id = module_id;
    local_side.requests_running_clock = requests_running_clock;
    local_side.requests_quarter_rate = requests_quarter_rate;
    local_side.is_x8 = offers_x8();
    local_side.adjusts_at_runtime = adjusts_at_runtime;
    return local_side;
  endfunction

  // Monitor can detect a header without data only by time. A restarted
  // remote is silent for 4 ms, and a test with longer pauses sets a higher
  // value
  localparam realtime HEADER_SILENCE_LIMIT = 3ms;

  function int unsigned reset_minimum();
    return shortened(state_timeout) / RESET_SHARE;
  endfunction

  function int unsigned linkerror_minimum();
    return shortened(state_timeout) * LINKERROR_FACTOR;
  endfunction

  local function int unsigned shortened(int unsigned clocks);
    return clocks < TIMEOUT_MOST ? clocks : TIMEOUT_MOST;
  endfunction

  // Derived from the seed only, so that all other random values of a seed stay
  // the same
  local function void draw_remote_behavior();
    int unsigned seed = $get_initial_random_seed();
    data_rate_e fastest[] = '{DataRate32Gt, DataRate48Gt, DataRate32Gt, DataRate64Gt};
    remote.fastest_rate = fastest[seed % 4];
    remote.deaf_time = seed % 3 == 1 ? (seed / 3 % DEAF_TIMES + 1) * DEAF_STEP :
                                       0;
    remote.counts_valid = $countones(seed) % 2;
    phy.draw_words(seed);
  endfunction

  function void post_randomize();
    draw_remote_behavior();
    phy.requests_quarter_rate = requests_quarter_rate;
    adapter.linkerror_residency = linkerror_minimum();
    sideband.header_silence_limit = HEADER_SILENCE_LIMIT;
    sideband.request_timeout = state_timeout * CLOCK_PERIOD;
    phy_port.fit_into(state_timeout * CLOCK_PERIOD);
  endfunction
endclass
