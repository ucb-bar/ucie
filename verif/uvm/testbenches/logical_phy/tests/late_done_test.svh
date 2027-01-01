// Remote ends the training in SBINIT with its {SBINIT done req} pending.
// Either it completes that message before it enters TRAINERROR, or the message
// is sent in TRAINERROR, because "any in-progress sideband packets must finish
// transmission before entering RESET state". The design can't distinguish the
// two cases. It responds in both, and the link comes up in a later training
class late_done_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 8;

  // Low time before a message and a part of the message itself
  localparam int unsigned DELAY_NS_MOST = 90;

  `uvm_component_utils(late_done_test)

  covergroup steps with function sample(bit is_before_start);
    option.per_instance = 1;
    option.comment = "SBINIT ends with {SBINIT done req} in transmission";
    ahead_of_message: coverpoint is_before_start;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    steps = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      end_link();
      start_training();
      abandon_handshake();
      bring_up_link();
      exchange_data();
    end
  endtask

  local task abandon_handshake();
    int unsigned previous_early_ends = env.remote.ends_before_messages;
    int unsigned previous_late_ends = env.remote.ends_after_messages;
    while (!env.remote.messages.is_open(SidebandMsgSbInitDoneReq)) @(control_vif.cb);
    #($urandom_range(DELAY_NS_MOST) * 1ns);
    if (env.remote.status.state != StateSbInit) return;
    -> env.remote.messages.spoiler.abandons_training;
    wait (env.remote.status.state != StateSbInit);
    if (env.remote.ends_before_messages != previous_early_ends) steps.sample(1);
    if (env.remote.ends_after_messages != previous_late_ends) steps.sample(0);
  endtask
endclass
