// Register with the number of words that the PHY can hold. The PHY model of
// these runs holds more words after the last clock edge than TOO_FEW, if the
// clock ends shortly after the data. A good test therefore passes with the
// reset value of the register and fails with TOO_FEW. The count belongs to the
// test that it was set for, so a write while the pattern arrives only takes
// effect in the next one.
//
// The other die sends the pattern that is judged with this die's count, so both
// dies take each step together.
class ucie_phy_words_trainer_seq extends ucie_basic_trainer_seq;
  localparam string PHY_WORDS = "tx_words_in_phy";
  localparam string RX_WORDS  = "rx_words_in_phy";

  // Words that the design's PHY needs, counted from its flops
  localparam int    TX_START   = 5;
  localparam int    RX_START   = 6;
  localparam int    TOO_FEW    = 3;
  localparam string LINK_WORDS = "remote_rx_terminated";
  localparam string POSTAMBLE  = "remote_rx_postamble_words";

  // Longer than any test
  localparam realtime LONGEST_STEP = 50us;

  `uvm_object_utils(ucie_phy_words_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task configure();
    uvm_reg_data_t sends, takes;
    super.configure();
    read_field(PHY_WORDS, PHY_WORDS, sends);
    read_field(PHY_WORDS, RX_WORDS, takes);
    if (sends != TX_START || takes != RX_START)
      `uvm_error("phy_word_counts_after_reset", $sformatf(
        "expected %0d words to send and %0d to take, actual %0d and %0d",
        TX_START, RX_START, sends, takes))
  endtask

  virtual task train(ltsm_state_e state);
    super.train(state);
    if (state == LtsmStateValTrainCenter)   try_counts(state, VALID_ONLY);
    if (state == LtsmStateDataTrainCenter1) try_counts(state, data_and_valid());
  endtask

  local task try_counts(ltsm_state_e state, bit [RESULT_LANES-1:0] group);
    int unsigned usual = cfg.postamble_words[log.die_index];
    set_postamble(0);
    try_one(state, group, RX_START, RX_START);
    try_one(state, group, TOO_FEW, TOO_FEW);
    try_one(state, group, RX_START, TOO_FEW);
    try_one(state, group, TOO_FEW, RX_START);
    write_field(PHY_WORDS, RX_WORDS, RX_START);
    set_postamble(usual);
    meet();
  endtask

  // Checkers use the same number as the register
  local task set_postamble(int unsigned words);
    write_field(LINK_WORDS, POSTAMBLE, words);
    cfg.postamble_words[log.die_index] = words;
  endtask

  // Waits for the other die to reach this point, unless a die went down
  local task meet();
    uvm_barrier step = uvm_barrier_pool::get_global("phy_words");
    step.set_threshold(NUM_DIES);
    fork begin
      fork
        step.wait_for();
        #(LONGEST_STEP);
      join_any
      disable fork;
    end join
  endtask

  local task try_one(
    ltsm_state_e state, bit [RESULT_LANES-1:0] group, int first, int later
  );
    test_result_t          result;
    bit [RESULT_LANES-1:0] wanted = first == TOO_FEW ? '0 : group;
    if (log.taken_down) return;
    write_field(PHY_WORDS, RX_WORDS, first);
    meet();
    fork begin
      fork
        if (later != first) begin
          @(posedge cfg.link_cfg[1 - log.die_index].link_vif.tx_valid);
          write_field(PHY_WORDS, RX_WORDS, later);
        end
      join_none
      point_test(state, ClockPhaseCenter, result);
      disable fork;
    end join
    meet();
    if (log.taken_down || !result.valid) return;
    `uvm_info("phy_word_counts", $sformatf(
      "%0d words and then %0d in %s, Lanes that pass 0x%0h", first, later,
      state.name(), result.lanes & group), UVM_LOW)
    if ((result.lanes & group) != wanted)
      `uvm_error("phy_words_result", $sformatf(
        {"expected Lanes 0x%0h to pass in %s with %0d words at its start and %0d ",
         "later, actual 0x%0h"}, wanted, state.name(), first, later,
        result.lanes & group))
  endtask
endclass
