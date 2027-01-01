// Traffic for a forwarded clock that parks after each burst. At first one die
// sends at a time and waits for the link to empty, so no later clock can push
// out the last word of a burst. Then both send short bursts at the same time.
class ucie_gated_vseq extends ucie_link_vseq;
  localparam int BURSTS    = 20;
  localparam int MAX_BURST = 24;

  // Longer than the postamble, so the clock has time to park
  localparam int MIN_IDLE_WORDS = 8;
  localparam int MAX_IDLE_WORDS = 64;

  bit do_retrain = 1;

  `uvm_object_utils(ucie_gated_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task traffic_both_ways();
    int unsigned parked [NUM_DIES];
    foreach (parked[i]) parked[i] = p_sequencer.m_clk_checker[i].gaps;
    for (int burst_index = 0; burst_index < BURSTS; burst_index++) begin
      int die = $urandom_range(NUM_DIES - 1, 0);

      // First burst from each die is a single word
      int words = (burst_index < NUM_DIES) ? 1 : $urandom_range(MAX_BURST, 1);
      if (burst_index < NUM_DIES) die = burst_index;
      send_burst(die, words);
      stay_idle();
    end
    short_bursts();
    foreach (parked[i]) check_parked(i, parked[i]);
    if (do_retrain) retrain_after_burst();
  endtask

  // Time limit for traffic reports an error if a word waits for the next
  // burst
  local task send_burst(int die, int words);
    tl_write_seq seq = tl_write_seq::type_id::create("seq");
    seq.num_words = words;
    seq.start(p_sequencer.request_sequencer[die]);
  endtask

  // Both dies send at the same time, so bursts and answers overlap at random
  local task short_bursts();
    fork begin
      foreach (p_sequencer.request_sequencer[i]) begin
        automatic int die = i;
        fork
          begin
            tl_burst_seq seq = tl_burst_seq::type_id::create("seq");
            seq.start(p_sequencer.request_sequencer[die]);
          end
        join_none
      end
      wait fork;
    end join
  endtask

  protected function int unsigned longest_postamble();
    int unsigned most [$] = cfg.postamble_words.max();
    return most[0];
  endfunction

  local task stay_idle();
    int  words = longest_postamble() +
                 $urandom_range(MAX_IDLE_WORDS, MIN_IDLE_WORDS);
    real ui_ps = 1000.0 / rate_gts(cfg.rate);
    #(words * UI_PER_WORD * ui_ps * 1ps);
  endtask

  local function void check_parked(int die, int unsigned gaps_at_start);
    if (p_sequencer.m_clk_checker[die].gaps == gaps_at_start)
      `uvm_error("clk_not_parked", $sformatf(
        "%s requested a gated clock, but the clock never stopped",
        ucie_env_cfg::die_name(die)))
  endfunction

  // Software on die A requests a retrain while the last words of a burst are
  // still in flight, and every one of them still has to arrive
  local task retrain_after_burst();
    tl_write_seq burst = tl_write_seq::type_id::create("burst");
    burst.num_words = MAX_BURST;
    stay_idle();
    foreach (p_sequencer.m_clk_checker[i]) p_sequencer.m_clk_checker[i].watch(0);
    fork
      burst.start(p_sequencer.request_sequencer[0]);
      begin
        wait (burst.all_sent);
        fork
          serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), 1);
          serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), 0);
        join
      end
    join
    send_burst(1, MAX_BURST);
  endtask
endclass
