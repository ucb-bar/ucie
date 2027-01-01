// One die is reset several times directly after a header without its data, and
// starts the link again. Checks that only this header is dropped, and that
// every later packet arrives unchanged
class sideband_selftest_lost_data_test extends sideband_selftest_random_test;
  localparam int unsigned RESETS = 10;

  // Several times the longest pause between the header and the data of a
  // complete packet
  localparam realtime SILENCE_LIMIT = 1us;
  localparam realtime SILENCE_MOST = 3us;

  `uvm_component_utils(sideband_selftest_lost_data_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    left_cfg.error_injection_enabled = 1;

    // Run with +waits_for_data shows the behavior of the monitors without the
    // limit
    if ($test$plusargs("waits_for_data")) return;
    left_cfg.header_silence_limit = SILENCE_LIMIT;
    right_cfg.header_silence_limit = SILENCE_LIMIT;
  endfunction

  virtual task run_stimulus();
    initialize_link();
    repeat (RESETS) begin
      sideband_lone_header_sequence last_packets =
          sideband_lone_header_sequence::type_id::create("last_packets");
      last_packets.start(env.m_left_agent.sequencer);
      #($urandom_range(int'(SILENCE_MOST), int'(SILENCE_LIMIT)) * 1ns);
      initialize_link();
    end
    #DRAIN_TIME;
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    check_count("left", env.m_left_agent.monitor);
    check_count("right", env.m_right_agent.monitor);
    check_count("watcher", env.m_watcher_agent.monitor);
  endfunction

  // Only the left die was reset. The left agent and the passive agent record
  // its packets as those from the remote
  local function void check_count(string name, sideband_monitor monitor);
    sideband_direction_e reset_side = name == "right"
        ? SidebandDirectionToRemote : SidebandDirectionFromRemote;
    foreach (monitor.channels[direction]) begin
      int unsigned expected = direction == reset_side ? RESETS : 0;
      int unsigned actual = monitor.channels[direction].dropped_headers;
      if (actual != expected)
        `uvm_error("dropped_headers", $sformatf(
            "expected %0d of the %s agent %s, actual %0d", expected, name,
            direction.name(), actual))
    end
  endfunction
endclass
