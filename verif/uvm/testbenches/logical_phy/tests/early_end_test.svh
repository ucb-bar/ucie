// Remote that reduces its width immediately, and that ignores a test after
// its own end request. Lanes fail in one direction only, because the dies then
// count the rounds differently. No die is allowed to do this, so the design can
// only end the training at its timeout. From then on the remote complies with
// the spec, and the link comes up
class early_end_test extends early_width_test;
  // Maximum residency of a state, and a message in transmission with its gap
  localparam real LATEST_SHARE = 1.5;
  localparam realtime SLACK = 500ns;

  `uvm_component_utils(early_end_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.is_done_with_tests_at_end = 1;
    cfg.may_fail_trainings = 1;
  endfunction

  protected virtual function void choose_failing_lanes();
    if ($urandom_range(1)) local_failing_lanes = draw_lanes_in_one_half();
    else remote_failing = draw_lanes_in_one_half();
  endfunction

  virtual task run_stimulus();
    fork
      correct_remote();
    join_none
    super.run_stimulus();
  endtask

  // Only the first training may fail, and only because of the missing response
  local task correct_remote();
    realtime limit = env.remote.residency_limit;
    realtime waited;
    wait (env.remote.status.state == StateMbInitRepairMb);
    waited = $realtime;
    wait (env.remote.status.state != StateMbInitRepairMb);
    waited = $realtime - waited;
    cfg.remote.is_done_with_tests_at_end = 0;

    // Remote has no residency in TRAINERROR
    if (env.remote.status.state inside {StateTrainError, StateReset}) begin
      `uvm_info("start_abandoned", $sformatf("after %0t", waited), UVM_LOW)
      if (waited < limit - SLACK || waited > limit * LATEST_SHARE + SLACK)
        `uvm_error("abandoned_in_time", $sformatf(
            "expected %0t to %0t in REPAIRMB, actual %0t", limit,
            limit * LATEST_SHARE, waited))
      wait (env.training_ends.trainings_failed > 0);
    end
    env.training_ends.may_fail_trainings = 0;
  endtask
endclass
