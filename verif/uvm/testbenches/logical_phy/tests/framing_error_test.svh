// Channel breaks one frame of Valid while data is sent in both directions,
// or an empty group after the frames where the clock runs through the gaps. The
// link has to retrain on its own and to transfer data again. The remote's data
// from that frame until the Retrain is lost, and none of the design's data is
class framing_error_test extends every_rate_test;
  localparam int unsigned EPISODES = 4;
  localparam int unsigned GROUPS_BEFORE_MOST = 100;
  localparam int unsigned FIRST_GROUP_PERCENT = 25;
  localparam int unsigned WRONG_UI_MOST = 3;
  localparam int unsigned GAP_PERCENT = 50;

  `uvm_component_utils(framing_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    repeat (EPISODES) begin
      fork
        send_both_ways();
        spoil_frame();
      join
      wait_for_arrival();

      // All data of the remote may have been lost before the Retrain
      exchange_data();
    end
  endtask

  local task spoil_frame();
    int unsigned groups_before = $urandom_range(99) < FIRST_GROUP_PERCENT ?
                                 0 : $urandom_range(GROUPS_BEFORE_MOST);

    // Without a clock the design can't sample Valid, and only a frame shows
    // where the groups begin
    if (cfg.requests_running_clock && happens(GAP_PERCENT))
      env.from_remote.break_gap(draw_wrong_ui(), groups_before + 1);
    else env.from_remote.break_frame(draw_wrong_ui(), groups_before);
    await_retrain();
    env.scoreboard.from_remote.forget();
    bring_up_link();
  endtask

  // RDI may still be in Active when the remote has left it. The check of the
  // Retrain has completed long before this time ends
  local task await_retrain();
    fork
      begin
        fork
          begin
            wait (env.remote.status.state == StatePhyRetrain);
            wait (env.framing_errors.is_retrained);
          end
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
    if (!env.framing_errors.is_retrained)
      `uvm_fatal("retrain_never_reached", "expected a Retrain, actual none")
  endtask

  // Fewer than four wrong UI never result in another frame or an empty group
  local function bit [GROUP_UI-1:0] draw_wrong_ui();
    bit [GROUP_UI-1:0] wrong;
    if (!std::randomize(wrong) with {
          $countones(wrong) inside {[1:WRONG_UI_MOST]};})
      `uvm_fatal("randomize_failed", "wrong UI")
    return wrong;
  endfunction
endclass
