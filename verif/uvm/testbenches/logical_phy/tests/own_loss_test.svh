// Clock Lane, Track or Valid of the design fails in the direction to the
// remote, which reports this in its result. The remote delays its own end of
// the training, so the design has to end it
class own_loss_test extends link_up_test;
  typedef enum int {FailedLaneClockP, FailedLaneClockN, FailedLaneTrack,
      FailedLaneValid} failed_lane_e;

  // Longer than the design may take, and far below the time limit of a state
  localparam realtime REMOTE_WAITS = 5us;

  `uvm_component_utils(own_loss_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
    cfg.skips_clock_check = 0;
    cfg.remote.wait_limit_after_loss = REMOTE_WAITS;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    failed_lane_e order[$] = '{FailedLaneClockP, FailedLaneClockN, FailedLaneTrack,
        FailedLaneValid};
    order.shuffle();
    super.run_stimulus();
    foreach (order[i]) begin
      end_link();
      fail_lane(order[i]);
      bring_up_link();
      exchange_data();
    end
    if (env.failed_results.failures_judged < order.size())
      `uvm_error("message_loss_detected", $sformatf(
          "expected a failed result for each of %0d Lanes, actual %0d",
          order.size(), env.failed_results.failures_judged))
  endtask

  local task fail_lane(failed_lane_e lost);
    int unsigned failed_before = env.training_ends.trainings_failed;
    `uvm_info("local_loss", lost.name(), UVM_LOW)
    case (lost)
      FailedLaneClockP: env.to_remote.faults.broken.clock_p = 1;
      FailedLaneClockN: env.to_remote.faults.broken.clock_n = 1;
      FailedLaneTrack:  env.to_remote.faults.broken.track = 1;
      default:          env.to_remote.faults.broken.valid = 1;
    endcase
    leave_to_reset();
    start_training();
    wait (env.training_ends.trainings_failed > failed_before);
    env.to_remote.faults.broken = '0;
    wait (env.remote.status.state == StateReset);
  endtask
endclass
