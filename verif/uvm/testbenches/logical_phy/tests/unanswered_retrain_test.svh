// Remote never responds to a Retrain that the local Adapter requests, and
// stays in Active. RDI has to enter LinkError by the timeout alone
class unanswered_retrain_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 3;
  localparam int unsigned LONGEST_WAIT = 2 * SHORT_TIMEOUT;

  local exit_watch watch;

  `uvm_component_utils(unanswered_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      request_without_success();
      bring_up_link();
      exchange_data();
    end
  endtask

  local task request_without_success();
    env.remote.rdi.holds_retrain_answer = 1;
    watch.start_over();
    fork
      request_local_retrain();
      wait_for_linkerror();
    join
    if (!watch.has_shown_state(StatusLinkError)) take_link_down();
    wait (env.remote.status.state == StateReset);
    env.remote.rdi.holds_retrain_answer = 0;
  endtask

  local task wait_for_linkerror();
    repeat (LONGEST_WAIT) begin
      if (watch.has_shown_state(StatusLinkError)) return;
      @(control_vif.cb);
    end
    `uvm_error("unanswered_retrain", "expected LinkError on RDI, actual never")
  endtask
endclass
