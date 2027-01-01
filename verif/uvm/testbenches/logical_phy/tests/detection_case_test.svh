// Shows in isolation where a sequence of good iterations of the Lane ID is
// detected. +PLACE is the position in a Receiver word where the pattern starts,
// +FIRST and +LAST are the first good iterations to test
class detection_case_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 16000;

  local int unsigned place;
  local int unsigned first = 1;
  local int unsigned last;

  `uvm_component_utils(detection_case_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    void'($value$plusargs("PLACE=%d", place));
    void'($value$plusargs("FIRST=%d", first));
    last = first;
    void'($value$plusargs("LAST=%d", last));
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.phy.start_place = place;
    cfg.remote.detection_state = StateMbInitRepairMb;
    cfg.remote.clean_iterations = pattern_judge::ITERATIONS_TO_DETECT;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.judging.has_link = 0;
    testbench_clock_vif.apply_reset();
    for (int unsigned i = first; i <= last; i++) begin
      cfg.remote.first_clean_iteration = i;
      if (i == first) start_training();
      try_once(i);
      if (i < last) end_link();
    end
  endtask

  local task try_once(int unsigned iteration);
    int unsigned ended_before = env.training_ends.links_ended;
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    active.goal = RequestActive;
    fork
      begin
        fork
          active.start(env.adapter.sequencer);
          wait (env.remote.status.state == StateMbTrainValVref);
          wait (env.training_ends.links_ended > ended_before);
        join_any
        `uvm_info("detection_test", $sformatf(
            "place %0d, first good iteration %0d, %s", place, iteration,
            env.training_ends.links_ended > ended_before ? "missed" : "found"),
            UVM_LOW)
        disable fork;
      end
    join
  endtask
endclass
