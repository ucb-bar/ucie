// Local Adapter asserts lp_linkerror in each step of SBINIT and of
// MBINIT.PARAM. A remote in a later step requests TRAINERROR long after the
// design entered it on its own, and still gets a response
class early_break_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 14;

  // Time from the remote's entry into SBINIT until after the end of
  // MBINIT.PARAM
  localparam int unsigned STEPS_NS = 2500;

  // Directly after one of the design's messages, before the next one is sent
  localparam int unsigned BEHIND_STEP_NS = 100;

  // First episodes of a seed end in MBINIT.PARAM or directly after it
  localparam int unsigned EPISODES_LATE = 4;
  localparam int unsigned END_OF_PARAMETERS_NS = 1000;
  local int unsigned episode;

  // Remote ends the training some time after the design did, or at its time
  // limit
  localparam int unsigned GIVES_UP_NS_MOST = 10000;

  typedef enum int {
      EarlyStepSendingPattern, EarlyStepOutOfResetSent, EarlyStepDoneReqSent, EarlyStepDoneRespSent,
      EarlyStepParametersSent, EarlyStepParametersAnswered, EarlyStepLaterMessageSent} early_step_e;

  local virtual rdi_if rdi_vif;
  local slow_stall_driver driver;
  local exit_watch watch;

  `uvm_component_utils(early_break_test)

  covergroup breaks with function sample(early_step_e step, bit is_requested_now);
    option.per_instance = 1;
    option.comment = "TRAINERROR out of SBINIT and MBINIT.PARAM";
    in_step: coverpoint step;
    asked: coverpoint is_requested_now;
    request_ltsm_state: cross in_step, asked {
      // No remote reaches these steps without the design's first message
      ignore_bins too_early = binsof(in_step) intersect {EarlyStepSendingPattern} &&
                              binsof(asked) intersect {1};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    breaks = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        slow_stall_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    end_link();
    repeat (EPISODES) begin
      break_early();
      if ($urandom_range(1)) continue;
      bring_up_link();
      exchange_data();
      end_link();
    end
    bring_up_link();
    exchange_data();
  endtask

  local task break_early();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    early_step_e step;
    bit is_requested_now;
    bit abandons_training = $urandom_range(1);
    bit is_late;
    active.goal = RequestActive;
    fork
      active.start(env.adapter.sequencer);
    join_none
    wait (rdi_vif.pl_state_sts === StatusReset && rdi_vif.pl_phyinrecenter === 1);
    watch.start_over();
    wait (env.remote.status.state == StateSbInit);

    // Design's first message and the end of SBINIT are only a short time
    // apart, and only a remote past that point requests TRAINERROR
    if (episode++ < EPISODES_LATE) begin
      while (reached_step() < EarlyStepParametersSent) @(rdi_vif.monitor_cb);
      #($urandom_range(END_OF_PARAMETERS_NS) * 1ns);
      is_late = 1;
    end else if ($urandom_range(2) == 0) #($urandom_range(STEPS_NS) * 1ns);
    else begin
      early_step_e aim = early_step_e'($urandom_range(EarlyStepLaterMessageSent,
          EarlyStepOutOfResetSent));
      while (reached_step() < aim) @(rdi_vif.monitor_cb);
      #($urandom_range(BEHIND_STEP_NS) * 1ns);
      is_late = aim >= EarlyStepDoneRespSent && $urandom_range(1);
    end
    driver.breaks_link = 1;

    // The design requests TRAINERROR itself here, so the two requests cross
    if (is_late) -> env.remote.messages.spoiler.abandons_training;
    wait (rdi_vif.pl_state_sts === StatusLinkError);
    step = reached_step();
    if (env.remote.status.state != StateReset && abandons_training) begin
      #($urandom_range(GIVES_UP_NS_MOST) * 1ns);
      if (env.remote.status.state != StateReset)
        -> env.remote.messages.spoiler.abandons_training;
    end
    wait (env.remote.status.state == StateReset);
    is_requested_now = watch.was_asked(SidebandMsgTrainErrorEntryReq);
    `uvm_info("early_interruption", $sformatf("%s, requested 0b%0b", step.name(), is_requested_now),
              UVM_LOW)
    breaks.sample(step, is_requested_now);
    wait (rdi_vif.pl_state_sts !== StatusLinkError &&
          env.remote.status.state inside {StateReset, StateSbInit});
  endtask

  // Derived from the design's messages so far
  local function early_step_e reached_step();
    if (watch.has_answered(SidebandMsgMbInitCalDoneReq)) return EarlyStepLaterMessageSent;
    if (watch.has_answered(SidebandMsgMbInitParamConfigurationResp))
      return EarlyStepParametersAnswered;
    if (watch.has_answered(SidebandMsgMbInitParamConfigurationReq))
      return EarlyStepParametersSent;
    if (watch.has_answered(SidebandMsgSbInitDoneResp)) return EarlyStepDoneRespSent;
    if (watch.has_answered(SidebandMsgSbInitDoneReq)) return EarlyStepDoneReqSent;
    if (watch.has_answered(SidebandMsgSbInitOutOfReset)) return EarlyStepOutOfResetSent;
    return EarlyStepSendingPattern;
  endfunction
endclass
