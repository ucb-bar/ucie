// Longest time for which the design's sideband is idle
class gap_watch extends uvm_subscriber #(sideband_packet);
  realtime longest_gap;
  local realtime last_end;

  `uvm_component_utils(gap_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    if (t.direction != SidebandDirectionToRemote) return;
    if (last_end != 0 && t.start_time - last_end > longest_gap)
      longest_gap = t.start_time - last_end;
    last_end = $realtime;
  endfunction

  function void start_over();
    longest_gap = 0;
  endfunction
endclass

// Remote calibrates its Receiver while both Adapters access each other's
// registers without a gap. The design always has packets to send, and the
// Track pattern may wait only for its own response
class busy_recalibration_test extends link_up_test;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned ACCESSES = 20;
  localparam int unsigned SEQUENCES = 2;

  // 1 if each Adapter has a single request open at a time, as with the mailbox.
  // The sideband then has gaps
  local bit has_single_requests;
  localparam int unsigned ADJUSTMENTS_MOST = 2;

  // Time until packets of both Adapters wait in the design
  localparam realtime FILLING_TIME = 2us;

  // Two packets with only the minimum gap of the spec between them, plus a
  // small margin for the crossing to the sideband clock
  localparam realtime SHORTEST_GAP = 32 * 1.25ns;
  localparam realtime GAP_TOLERANCE = 20ns;

  local gap_watch gaps;
  local bit is_calibrating;
  local int unsigned busy_rounds;

  `uvm_component_utils(busy_recalibration_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.sideband.response_delay.set_range(0, 0);
    has_single_requests = $get_initial_random_seed() % 3 == 0;
    cfg.adjusts_at_runtime = $urandom_range(1);
    cfg.remote.adjusts_at_runtime = $urandom_range(1);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    gaps = gap_watch::type_id::create("gaps", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(gaps.analysis_export);
  endfunction

  virtual task run_stimulus();
    int unsigned patterns_before;
    env.forwarded_down.has_single_requests = has_single_requests;
    super.run_stimulus();
    patterns_before = env.track_patterns.patterns_started;
    repeat (ROUNDS) calibrate_beside_accesses();
    if (env.track_patterns.patterns_started != patterns_before + ROUNDS)
      `uvm_error("track_during_accesses", $sformatf(
          "expected %0d patterns, actual %0d", ROUNDS,
          env.track_patterns.patterns_started - patterns_before))
    if (busy_rounds == 0 && !has_single_requests)
      `uvm_error("sideband_without_break",
                 "expected a round without a gap between the design's packets, actual none")
  endtask

  local task calibrate_beside_accesses();
    is_calibrating = 1;
    fork
      keep_busy(env.sideband.sequencer);
      keep_busy(env.adapter_messages.bus.sequencer);
      begin
        #(FILLING_TIME);
        gaps.start_over();
        env.remote.recalibration.calibrate($urandom_range(ADJUSTMENTS_MOST));
        if (gaps.longest_gap <= SHORTEST_GAP + GAP_TOLERANCE) busy_rounds++;
        `uvm_info("busy_recalibration", $sformatf(
            "at most %0t between two packets of the design", gaps.longest_gap),
            UVM_LOW)
        is_calibrating = 0;
      end
    join
    exchange_data();
  endtask

  local task keep_busy(sideband_sequencer sequencer);
    fork
      begin
        repeat (has_single_requests ? 1 : SEQUENCES)
          fork
            while (is_calibrating) use_registers(sequencer);
          join_none
        wait fork;
      end
    join
  endtask

  local task use_registers(sideband_sequencer sequencer);
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    if (!access.randomize() with {
          accesses == (has_single_requests ? 1 : ACCESSES);})
      `uvm_fatal("randomize_failed", "accesses")
    access.start(sequencer);
  endtask
endclass
