// Software's Start begins a training without a responding remote. Start is
// still set when the training fails, and must not start the next one. Neither
// the local Adapter nor the remote requests one, so the design stays in RESET
// until a new Start
class failed_start_test extends link_up_test;
  localparam int unsigned EPISODES = 5;
  localparam int unsigned REST_NS_LEAST = 2000;
  localparam int unsigned REST_NS_MOST = 4000;

  // Other checkers check the time until the failure
  localparam realtime TIME_TO_FAIL = 200us;

  `uvm_component_utils(failed_start_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.starts_training = 0;
    cfg.may_fail_trainings = 1;
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      env.remote.hold_in_reset(1);
      end_link();
      leave_alone();
      start_training();
      fail_training();
      leave_alone();
      env.remote.hold_in_reset(0);
      start_training();
      bring_up_link();
      exchange_data();
    end
  endtask

  local task fail_training();
    fork
      begin
        fork
          begin
            wait (control_vif.link_state === LINK_IN_SBINIT);
            wait (control_vif.link_state !== LINK_IN_SBINIT);
          end
          #(TIME_TO_FAIL);
        join_any
        disable fork;
      end
    join
  endtask

  // Local Adapter only returns RDI to Reset, and after that no side sends a
  // request
  local task leave_alone();
    #1us;
    if (rdi_vif.pl_state_sts !== StatusReset) leave_to_reset();
    wait (control_vif.link_state === LINK_IN_RESET);
    #(cfg.reset_minimum() * logical_phy_config::CLOCK_PERIOD);
    #($urandom_range(REST_NS_MOST, REST_NS_LEAST) * 1ns);
    `uvm_info("link_without_remote", $sformatf("the design's state %0d", control_vif.link_state),
              UVM_LOW)
  endtask
endclass
