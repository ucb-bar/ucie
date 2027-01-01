// Remote loses its power while the design's request to end a recalibration
// is on the wire, or shortly before or after that. The design's requests until
// then were correct, and no state of the old flow may continue in the next link
class cut_recalibration_test extends domain_reset_test;
  localparam int unsigned FLOWS = 8;
  localparam int unsigned TRACKING_NS_MOST = 500;

  // Time from the notification of an injected fault until software ends the
  // flow. This is shorter than a message, so that the end precedes the last bit
  // of the message
  localparam int unsigned CLOCKS_AHEAD_LEAST = 16;
  localparam int unsigned CLOCKS_AHEAD_MOST = 40;
  localparam int unsigned CUT_NS_MOST = 120;
  localparam int unsigned UNAWARE_NS_MOST = 2000;

  `uvm_component_utils(cut_recalibration_test)

  covergroup cuts with function sample(bit is_on_wire);
    option.per_instance = 1;
    option.comment = "RECAL-03, power lost as the design ends a flow";
    in_our_request: coverpoint is_on_wire;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cuts = new();
  endfunction

  virtual task run_stimulus();
    control_vif.recal_enable = 1;
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    for (int unsigned i = 0; i < FLOWS; i++) begin
      begin_flow();
      finish_flow();
      if (i % 2 == 0) remove_remote();
      else while (control_vif.cb.recal_busy !== 0) @(control_vif.cb);
      exchange_data();
    end
  endtask

  local task begin_flow();
    @(control_vif.cb);
    control_vif.cb.recal_start <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_start <= 0;
    while (control_vif.cb.recal_is_tracking !== 1) @(control_vif.cb);
    #($urandom_range(TRACKING_NS_MOST) * 1ns);
  endtask

  local task finish_flow();
    uvm_event_pool::get_global("finish_is_near").trigger();
    repeat ($urandom_range(CLOCKS_AHEAD_MOST, CLOCKS_AHEAD_LEAST))
      @(control_vif.cb);
    control_vif.cb.recal_finish <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_finish <= 0;
    @(control_vif.cb);
  endtask

  protected virtual task remove_remote();
    realtime cut_at;
    #($urandom_range(CUT_NS_MOST) * 1ns);
    cut_at = $realtime;
    env.remote.power.cut_now();
    sideband_cuts.cuts[SidebandDirectionFromRemote] = 1;
    #((CUT_NS_MOST + $urandom_range(UNAWARE_NS_MOST)) * 1ns);
    cuts.sample(sideband_cuts.last.message == SidebandMsgRecalTrackPatternDoneReq &&
                sideband_cuts.last.start_time <= cut_at &&
                sideband_cuts.last_end > cut_at);
    sideband_cuts.cuts[SidebandDirectionToRemote] = 1;
    testbench_clock_vif.apply_reset($urandom_range(RESET_CLOCKS_MOST, RESET_CLOCKS_LEAST));
    if ($urandom_range(1)) start_training();
    bring_up_link();
  endtask
endclass
