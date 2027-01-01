// Die's usual tests in pairs, with one wrong UI on Valid after the end of
// the first pattern. The gated clock stops soon afterwards, so the other die's
// PHY may hold that UI and deliver it with the start of the second pattern. The
// second pattern is intact and has to pass on every Lane, at the usual limits.
class ucie_left_valid_trainer_seq extends ucie_burst_trainer_seq;
  localparam int GROUP_UI = burst_settings::GROUP_UI;

  local bit spoiled;

  `uvm_object_utils(ucie_left_valid_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function bit runs(string part);
    return 0;
  endfunction

  virtual task train(ltsm_state_e state);
    super.train(state);
    if (state == LtsmStateValTrainCenter)
      test_pairs(state, VALID_ONLY, USUAL_VALID_UI);
    if (state == LtsmStateDataTrainCenter1)
      test_pairs(state, data_and_valid(), USUAL_UI);
  endtask

  // Error is injected once at each UI after the pattern in which the clock
  // is guaranteed to run
  local task test_pairs(
    ltsm_state_e state, bit [RESULT_LANES-1:0] group, int pattern_ui
  );
    int places [POSTAMBLE_UI];
    foreach (places[i]) places[i] = i;
    places.shuffle();
    foreach (places[i]) try_pair(state, group, pattern_ui, places[i]);
  endtask

  local task try_pair(
    ltsm_state_e state, bit [RESULT_LANES-1:0] group, int pattern_ui, int wrong_ui
  );
    virtual link_if        link_vif = cfg.link_cfg[log.die_index].link_vif;
    bit [RESULT_LANES-1:0] data     = group & ~VALID_ONLY;
    test_result_t          first, second;
    bit                    rested;
    if (log.taken_down) return;
    spoiled = 0;
    fork begin
      fork
        turn_valid(pattern_ui / GROUP_UI - 1, GROUP_UI + wrong_ui, spoiled);
      join_none
      point_test(state, ClockPhaseCenter, first);
      disable fork;
    end join
    link_vif.noise_valid = 0;
    rested = link_vif.clock_rests();
    point_test(state, ClockPhaseCenter, second);
    `uvm_info("left_valid", $sformatf(
      "UI %0d after the pattern wrong on Valid in %s, Lanes that pass 0x%0h, 0x%0h",
      wrong_ui, state.name(), first.lanes, second.lanes), UVM_LOW)
    if (!first.valid || !second.valid) return;
    if (!spoiled || !rested)
      `uvm_error("left_valid_case", $sformatf(
        "the clock did not stop after a wrong UI, spoiled %b, stopped %b",
        spoiled, rested))

    // Spec doesn't define whether Valid after the end counts as an error,
    // but the data has no error
    if ((first.lanes & data) != data)
      `uvm_error("left_valid_data", $sformatf(
        "expected Lanes 0x%0h to pass in %s with UI %0d after them wrong, actual 0x%0h",
        data, state.name(), wrong_ui, first.lanes & data))
    if ((second.lanes & group) != group)
      `uvm_error("left_valid_result", $sformatf({
        "expected Lanes 0x%0h to pass in %s, actual 0x%0h, UI %0d after the pattern ",
        "before was wrong on Valid"}, group, state.name(),
        second.lanes & group, wrong_ui))
  endtask
endclass
