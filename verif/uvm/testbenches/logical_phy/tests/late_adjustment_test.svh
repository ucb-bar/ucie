// Remote calibrates its Receiver while its Adapter sends many messages, and
// a Retrain occurs. The remote's requests wait behind the messages of the
// Adapter, so a request that it issued in ACTIVE may be on the wire only in
// PHYRETRAIN. The design responds to a TX adjust request while it is in ACTIVE
// itself. The first flow has sufficient time
class late_adjustment_test extends link_up_test;
  localparam int unsigned EPISODES = 10;
  localparam int unsigned TALKERS = 6;
  localparam int unsigned ADJUSTMENTS = 3;
  localparam int unsigned RETRAIN_NS_MOST = 12000;

  // Longer than the time limit of a response
  localparam int unsigned FLOW_CLOCKS_MOST = 2 * STATE_TIMEOUT;

  local bit is_over;
  local bit [15:0] sent;

  `uvm_component_utils(late_adjustment_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.adjusts_at_runtime = 1;
    cfg.remote.adjusts_at_runtime = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    calibrate_undisturbed();
    repeat (EPISODES) begin
      is_over = 0;
      fork
        env.remote.recalibration.calibrate(ADJUSTMENTS);
        repeat_talk();
        leave_active();
      join
      exchange_data();
    end
  endtask

  local task calibrate_undisturbed();
    fork
      begin
        fork
          env.remote.recalibration.calibrate(ADJUSTMENTS);
          repeat (FLOW_CLOCKS_MOST) @(control_vif.cb);
        join_any
        disable fork;
      end
    join
  endtask

  local task leave_active();
    #($urandom_range(RETRAIN_NS_MOST) * 1ns);
    if ($urandom_range(1)) request_local_retrain();
    else env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    is_over = 1;
    bring_up_link();
  endtask

  local task repeat_talk();
    fork
      begin
        repeat (TALKERS) fork
          while (!is_over) talk();
        join_none
        wait fork;
      end
    join
  endtask

  // Addressed to the local Adapter, which ignores it
  local task talk();
    early_message_sequence message =
        early_message_sequence::type_id::create("message");
    message.number = sent++;
    message.start(env.sideband.sequencer);
  endtask
endclass
