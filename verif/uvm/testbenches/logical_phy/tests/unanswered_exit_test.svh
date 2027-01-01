// Remote never responds to a LinkReset or Disabled of the local Adapter, or
// to its request for Active after the training. RDI has to enter LinkError by
// the timeout alone, and the link comes up again
class unanswered_exit_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 6;
  localparam int unsigned LONGEST_WAIT = 2 * SHORT_TIMEOUT;
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] LINKINIT_CODE = 4;

  local exit_watch watch;

  `uvm_component_utils(unanswered_exit_test)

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
    for (int unsigned i = 0; i < EPISODES; i++) begin
      request_without_success(i % 2 == 1);
      bring_up_link();
      exchange_data();
    end
    train_without_success();
    bring_up_link();
    exchange_data();
  endtask

  local task train_without_success();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    active.goal = RequestActive;
    end_link();
    env.remote.rdi.holds_answers = 1;
    fork
      active.start(env.adapter.sequencer);
    join_none
    wait (control_vif.link_state === LINKINIT_CODE);
    watch.start_over();
    wait_for_linkerror();
    wait (control_vif.link_state === RESET_CODE &&
          env.remote.status.state == StateReset);
    env.remote.rdi.holds_answers = 0;
  endtask

  local task request_without_success(bit is_disabled);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    env.remote.rdi.holds_exit_answer = 1;
    watch.start_over();
    change.goal = is_disabled ? RequestDisabled : RequestLinkReset;
    fork
      change.start(env.adapter.sequencer);
      wait_for_linkerror();
    join

    // If LinkError doesn't occur, the next episode still requires a new link
    if (!watch.has_shown_state(StatusLinkError)) take_link_down();
    wait (env.remote.status.state == StateReset);
    env.remote.rdi.holds_exit_answer = 0;
  endtask

  local task wait_for_linkerror();
    repeat (LONGEST_WAIT) begin
      if (watch.has_shown_state(StatusLinkError)) return;
      @(control_vif.cb);
    end
    `uvm_error("unanswered_exit", "expected LinkError on RDI, actual never")
  endtask
endclass
