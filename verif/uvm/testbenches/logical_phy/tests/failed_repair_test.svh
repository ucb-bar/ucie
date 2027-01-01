// Software writes Start for a repair, and a training fails before any Retrain
// has started the repair. Busy stays set, and the next Retrain performs the
// repair. After that the link fails in a Retrain that has started a repair.
// That ends the attempt, so Busy is cleared and the following Retrain repairs
// nothing
class failed_repair_test extends software_repair_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned CLOCKS_TO_SETTLE = 8;
  localparam logic [3:0] SBINIT_CODE = 1;

  `uvm_component_utils(failed_repair_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    fork
      begin
        fork
          clear_busy();
        join_none
        start_training();
        bring_up_link();
        predict_link();
        check_link();
        fail_before_retrain();
        fail_in_retrain();
        disable fork;
      end
    join
  endtask

  // Remote doesn't respond, so SBINIT times out
  local task fail_before_retrain();
    int unsigned lane = draw_lane();
    end_link();
    env.remote.hold_in_reset(1);
    request_repair(lane);
    start_training();
    wait (control_vif.link_state === SBINIT_CODE);
    wait (control_vif.link_state !== SBINIT_CODE);
    wait (control_vif.link_state === RESET_CODE);
    check_busy("busy_held", 1);
    env.remote.hold_in_reset(0);
    bring_up_link();
    predict_link();
    check_link();
    check_busy("busy_held", 1);
    retrain_for(lane);
  endtask

  local task fail_in_retrain();
    int unsigned lane = draw_lane();
    request_repair(lane);
    fork
      request_local_retrain();
    join_none
    wait (control_vif.link_state === PHYRETRAIN_CODE);
    end_link();
    wait (control_vif.link_state === RESET_CODE);
    check_busy("busy_ends", 0);
    bring_up_link();
    predict_link();
    check_link();
    retrain();
    if (requests.local_request != RetrainEncodingTxSelfCal)
      `uvm_error("repair_as_requested", $sformatf(
          "expected no repair after a failed one, actual %s",
          requests.local_request.name()))
    check_link();
    exchange_data();
  endtask

  local function int unsigned draw_lane();
    int unsigned lane;
    do lane = $urandom_range(is_x8() ? HALF_LANES - 1 : DATA_LANES - 1);
    while (!has_way_out(lane));
    return lane;
  endfunction

  local task check_busy(string rule, bit expected);
    repeat (CLOCKS_TO_SETTLE) @(control_vif.cb);
    if (control_vif.is_runtime_test_busy !== expected)
      `uvm_error(rule, $sformatf("expected Busy 0b%0b, actual 0b%b", expected,
                                 control_vif.is_runtime_test_busy))
  endtask
endclass
