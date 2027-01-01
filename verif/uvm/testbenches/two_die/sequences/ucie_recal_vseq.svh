// Recalibrates the receivers while the link is up, first with the link idle,
// then under bursts of traffic with independent timing at both dies, and once
// with a retrain during it. The scoreboard detects a lost or changed word.
class ucie_recal_vseq extends ucie_link_vseq;
  // Recalibrations of each die under traffic
  localparam int ROUNDS       = 8;
  localparam int MAX_HOLD_NS  = 2000;
  localparam int IDLE_HOLD_NS = 1000;
  localparam int MAX_REST_NS  = 3000;

  // Long enough for the link to leave ACTIVE with Track still on
  localparam int LONG_HOLD_NS = 6000;

  // Retrains whose first messages cross the end of a recalibration, which is
  // one step later each time
  localparam int CROSSINGS        = 24;
  localparam int CROSSING_STEP_NS = 25;

  `uvm_object_utils(ucie_recal_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task traffic_both_ways();
    super.traffic_both_ways();
    if (runs("active")) recalibrate_in_active();
    if (runs("retrain") && links_up()) retrain_in_the_middle(LONG_HOLD_NS);

    // Takes long, so it only runs if selected
    if (cfg.wants_only("cross")) foreach (p_sequencer.regs[i])
      for (int crossing_index = 0; crossing_index < CROSSINGS && links_up(); crossing_index++)
        retrain_in_the_middle(crossing_index * CROSSING_STEP_NS, i, 1);
    if (links_up()) super.traffic_both_ways();
  endtask

  local task recalibrate_in_active();
    int unsigned earlier [NUM_DIES];
    foreach (earlier[i]) begin
      earlier[i] = p_sequencer.m_recal_checker[i].done;
      recalibrate(i, 0);
    end
    check_count(earlier, 0);
    foreach (earlier[i]) recalibrate(i, 1, IDLE_HOLD_NS);
    check_count(earlier, 1);
    fork
      send_bursts();
      repeat (ROUNDS) recalibrate_after_rest(0);
      repeat (ROUNDS) recalibrate_after_rest(1);
    join
    check_count(earlier, ROUNDS + 1);
    super.traffic_both_ways();
  endtask

  local task send_bursts();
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

  // End of ACTIVE also ends a recalibration, and the link has to come back
  // from the retrain as usual. Software can't detect when this happens, so it
  // may request the end of the recalibration at any time. The request must not
  // cause a second retrain.
  local task retrain_in_the_middle(int hold_ns, int die = 0, bit in_entry = 0);
    int unsigned earlier [NUM_DIES];
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStateActive);
    foreach (p_sequencer.m_clk_checker[i]) p_sequencer.m_clk_checker[i].watch(0);
    fork
      recalibrate(die, 1, hold_ns, in_entry);
      begin
        #(MAX_HOLD_NS * 1ns);
        fork
          serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), 1);
          serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), 0);
        join
      end
    join
    foreach (earlier[i])
      if (cfg.log[i].visits(LtsmStateActive) != earlier[i] + 1)
        `uvm_error("recal_retrain", $sformatf(
          "expected %s back in ACTIVE once after one retrain, it was %0d times",
          ucie_env_cfg::die_name(i), cfg.log[i].visits(LtsmStateActive) - earlier[i]))
  endtask

  local task recalibrate_after_rest(int die);
    #($urandom_range(MAX_REST_NS) * 1ns);
    recalibrate(die, 1);
  endtask

  local task recalibrate(
    int die, bit enable, int hold_ns = $urandom_range(MAX_HOLD_NS),
    bit in_entry = 0
  );
    ucie_recal_seq seq = ucie_recal_seq::type_id::create("seq");
    seq.cfg        = cfg;
    seq.regs       = p_sequencer.regs[die];
    seq.log        = cfg.log[die];
    seq.enable     = enable;
    seq.hold_time  = hold_ns * 1ns;
    seq.in_retrain = in_entry;
    seq.start(p_sequencer.register_sequencer[die]);
  endtask

  // Track is driven by the other die
  local function void check_count(int unsigned earlier [NUM_DIES], int wanted);
    foreach (earlier[i])
      if (p_sequencer.m_recal_checker[i].done - earlier[i] != wanted)
        `uvm_error("recal_count", $sformatf(
          "expected %s to send Track %0d times, it did so %0d times",
          ucie_env_cfg::die_name(i), wanted,
          p_sequencer.m_recal_checker[i].done - earlier[i]))
  endfunction
endclass
