// Each side calibrates its Receiver during data transfer, separately or both at
// once. A Retrain interrupts some flows, which still have to be finished. Other
// Retrains occur between two flows and must not affect the second one
class recalibration_test extends every_rate_test;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned CUT_PERCENT = 30;
  localparam int unsigned RETRAIN_PERCENT = 40;
  localparam int unsigned ADJUSTS_PERCENT = 85;
  localparam int unsigned ADJUSTMENTS_MOST = 2;
  localparam int unsigned PAUSE_CLOCKS_MOST = 2000;

  // Sufficient for the slowest responses, some of them Stalls
  localparam realtime LONGEST_FLOW = 40us;

  `uvm_component_utils(recalibration_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    draw_termination();
    draw_threshold();
    cfg.adjusts_at_runtime = happens(ADJUSTS_PERCENT);
    cfg.remote.adjusts_at_runtime = happens(ADJUSTS_PERCENT);
  endfunction

  virtual task run_stimulus();
    stalled_adjustment_catcher catcher =
        stalled_adjustment_catcher::type_id::create("catcher");
    catcher.recalibration = env.remote.recalibration;
    uvm_report_cb::add(null, catcher);
    control_vif.recal_enable = 1;
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    repeat (ROUNDS) begin
      bit is_cut = happens(CUT_PERCENT);
      fork
        send_both_ways();
        if (is_cut) begin
          #($urandom_range(5000, 200) * 1ns);
          env.remote.request_retrain();
          wait (env.remote.status.state == StatePhyRetrain);
        end
        within_time();
      join
      if (is_cut) bring_up_link();
      wait_for_arrival();
      if (happens(RETRAIN_PERCENT)) begin
        env.remote.request_retrain();
        wait (env.remote.status.state == StatePhyRetrain);
        bring_up_link();
      end
    end
  endtask

  local task within_time();
    bit is_through;
    fork
      begin
        fork
          begin
            calibrate();
            is_through = 1;
          end
          #(LONGEST_FLOW);
        join_any
        disable fork;
      end
    join
    if (!is_through)
      `uvm_error("recalibration_ends", $sformatf(
          "expected the end within %0t, actual none", LONGEST_FLOW))
  endtask

  local task calibrate();
    randcase
      1: calibrate_local();
      1: env.remote.recalibration.calibrate($urandom_range(ADJUSTMENTS_MOST));
      1: fork
        calibrate_local();
        env.remote.recalibration.calibrate($urandom_range(ADJUSTMENTS_MOST));
      join
    endcase
  endtask

  // Follows the registers, as software does
  local task calibrate_local();
    @(control_vif.cb);
    control_vif.cb.recal_start <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_start <= 0;
    do @(control_vif.cb);
    while (control_vif.cb.recal_is_tracking !== 1 && is_in_active());
    if (is_in_active()) finish_local_request();
    do @(control_vif.cb); while (control_vif.cb.recal_busy !== 0);
  endtask

  local function bit is_in_active();
    return env.remote.status.state == StateActive;
  endfunction

  // Adjustment ends the flow without a request of software, after its final
  // response
  local task finish_local_request();
    repeat ($urandom_range(PAUSE_CLOCKS_MOST)) @(control_vif.cb);
    if (!is_in_active()) return;
    if (env.remote.status.has_runtime_adjustment() && $urandom_range(1)) begin
      control_vif.cb.recal_adjustment <= ADJUSTMENT_BITS'($urandom());
      control_vif.cb.recal_adjust <= 1;
      @(control_vif.cb);
      control_vif.cb.recal_adjust <= 0;
    end else begin
      control_vif.cb.recal_finish <= 1;
      @(control_vif.cb);
      control_vif.cb.recal_finish <= 0;
    end
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    env.recalibrations.expect_a_finished_flow();
  endfunction
endclass
