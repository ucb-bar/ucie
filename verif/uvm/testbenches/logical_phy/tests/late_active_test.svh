// Training is complete and the local Adapter requests Active late. The link
// waits for this in LINKINIT, for at most the time limit of a state. If the
// Adapter never requests Active, the design ends the training
class late_active_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam realtime LIMIT = SHORT_TIMEOUT * logical_phy_config::CLOCK_PERIOD;
  localparam realtime LONGEST_WAIT = LIMIT * 1.5;
  localparam int unsigned EPISODES = 4;
  localparam int unsigned PERCENT_MOST = 90;

  // From the last word of the training to the state on RDI
  localparam realtime SLACK = 1us;
  localparam logic [3:0] LINKINIT_CODE = 4;

  `uvm_component_utils(late_active_test)

  covergroup waits with function sample(int unsigned share, bit is_requested_now);
    option.per_instance = 1;
    option.comment = "TRAIN-13, LINKINIT with a slow Adapter";
    asked: coverpoint is_requested_now;
    percent: coverpoint share iff (is_requested_now) {
      bins early = {[0:33]};
      bins half = {[34:66]};
      bins late = {[67:PERCENT_MOST]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    waits = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;

    // Causes the design to time out first
    cfg.remote.extra_residency_percent = remote_choices::EXTRA_RESIDENCY_MOST;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      send_late_request($urandom_range(PERCENT_MOST));
      never_request();
    end
  endtask

  // Software starts the training, and the Adapter only takes RDI to Reset
  local task train_alone();
    end_link();
    leave_to_reset();
    start_training();
    wait (control_vif.link_state === LINKINIT_CODE);
  endtask

  local task send_late_request(int unsigned share);
    train_alone();
    waits.sample(share, 1);
    `uvm_info("link_error_episode", $sformatf("requests after %0d percent", share), UVM_LOW)
    #(share * LIMIT / 100);
    if (control_vif.link_state !== LINKINIT_CODE)
      `uvm_error("linkinit_waits", $sformatf(
          "expected LINKINIT for %0t, actual state %0d after %0d percent",
          LIMIT, control_vif.link_state, share))
    bring_up_link();
    exchange_data();
  endtask

  local task never_request();
    realtime entered_at;
    train_alone();
    entered_at = $realtime;
    waits.sample(0, 0);
    `uvm_info("link_error_episode", "never requests", UVM_LOW)
    fork
      begin
        fork
          wait (control_vif.link_state !== LINKINIT_CODE);
          #(LONGEST_WAIT + SLACK);
        join_any
        disable fork;
      end
    join
    if (control_vif.link_state === LINKINIT_CODE ||
        $realtime - entered_at < LIMIT - SLACK)
      `uvm_error("linkinit_ends_in_time", $sformatf(
          "expected an end %0t after LINKINIT began, actual state %0d at %0t",
          LIMIT, control_vif.link_state, $realtime - entered_at))
    if (control_vif.link_state === LINKINIT_CODE) take_link_down();
    wait (env.remote.status.state == StateReset);
    bring_up_link();
    exchange_data();
  endtask
endclass
