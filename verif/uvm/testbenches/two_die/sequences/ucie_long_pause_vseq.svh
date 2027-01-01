// Many pauses in ACTIVE during which a gated clock is parked, most of them
// around the time after which a receiver treats a clock as stopped. After each
// pause either die or both write a few words and read them back, so the first
// word after a pause contains data that is compared, on both sides.
class ucie_long_pause_vseq extends ucie_gated_vseq;
  localparam int      ROUNDS     = 200;

  // Minimum number of pauses that have to be longer than this, for each die
  localparam realtime LONG_PAUSE = clk_mode_checker::LONG_REST;
  localparam int      LEAST_LONG = 100;
  localparam int      MOST_WORDS = 3;

  // Clock with which the receiver counts
  localparam realtime CLOCK      = 1.25ns;

  // Maximum time between the starts of the two dies in one round, in ns
  localparam int      MOST_APART = 40;

  `uvm_object_utils(ucie_long_pause_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task traffic_both_ways();
    int unsigned rested [NUM_DIES];
    foreach (rested[i]) rested[i] = p_sequencer.m_clk_checker[i].long_rests;
    repeat (ROUNDS) begin
      pause();
      send_round($urandom_range((1 << NUM_DIES) - 1, 1));
    end
    foreach (rested[i]) begin
      int unsigned count = p_sequencer.m_clk_checker[i].long_rests - rested[i];
      `uvm_info("long_sideband_pause", $sformatf(
        "the clock of %s rested %0d times for more than %0.0f ns",
        ucie_env_cfg::die_name(i), count, LONG_PAUSE / 1ns), UVM_LOW)
      if (count < LEAST_LONG)
        `uvm_error("long_pause_case", $sformatf(
          "expected %0d long pauses of %s at least, actual %0d", LEAST_LONG,
          ucie_env_cfg::die_name(i), count))
    end
    super.traffic_both_ways();
  endtask

  // Postamble precedes the pause, so the clock is parked for the full
  // random time
  local task pause();
    int  clocks;
    real ui_ps = 1000.0 / rate_gts(cfg.rate);
    if (!std::randomize(clocks) with {
      clocks dist {[80:140] :/ 60, [141:400] :/ 30, [401:2000] :/ 10};
    }) `uvm_fatal("randomize", "expected a length for the pause, actual none")
    #(longest_postamble() * UI_PER_WORD * ui_ps * 1ps + clocks * CLOCK);
  endtask

  local task send_round(bit [NUM_DIES-1:0] senders);
    fork begin
      foreach (senders[i]) if (senders[i]) begin
        automatic int die = i;
        fork
          begin
            tl_traffic_seq seq = tl_traffic_seq::type_id::create("seq");
            seq.num_words = $urandom_range(MOST_WORDS, 1);
            #($urandom_range(MOST_APART) * 1ns);
            seq.start(p_sequencer.request_sequencer[die]);
          end
        join_none
      end
      wait fork;
    end join
  endtask
endclass
