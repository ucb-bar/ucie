// Both Adapters continue to access each other's registers while the link
// trains. The design's training messages therefore wait behind other packets,
// and the remote is first in steps where this is impossible otherwise. The link
// has to come up regardless
class busy_training_test extends link_up_test;
  localparam int unsigned TRAININGS = 4;
  localparam int unsigned ACCESSES = 40;
  localparam int unsigned LONG_TIMEOUT = 96000;

  `uvm_component_utils(busy_training_test)

  // Without the accesses the remote is never first in either of them
  localparam sideband_msg_e STEPS[] = '{SidebandMsgMbInitParamConfigurationReq,
                                            SidebandMsgMbTrainValVrefStartReq};

  covergroup firsts with function sample(sideband_msg_e step, bit is_first);
    option.per_instance = 1;
    option.comment = "MBTRAIN-01, the remote sends its request before the design does";
    asked: coverpoint step {
      bins steps[] = {SidebandMsgMbInitParamConfigurationReq,
                      SidebandMsgMbTrainValVrefStartReq};
    }
    remote_first: coverpoint is_first {bins yes = {1};}
    both: cross asked, remote_first;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    firsts = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = LONG_TIMEOUT;
    cfg.sideband.response_delay.set_range(0, 0);
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (TRAININGS) begin
      start_over();
      start_training();
      fork
        use_registers(env.sideband.sequencer);
        use_registers(env.adapter_messages.bus.sequencer);
        bring_up_link();
      join
      exchange_data();
    end
  endtask

  // PHY refuses accesses while the sideband is down
  local task use_registers(sideband_sequencer sequencer);
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    if (!access.randomize() with {accesses == ACCESSES;})
      `uvm_fatal("randomize_failed", "accesses")
    wait (env.remote.status.state inside {[StateMbInitParam:StateLinkInit]});
    access.start(sequencer);
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    foreach (STEPS[i]) begin
      int unsigned times;
      if (env.order_coverage.remote_was_first.exists(STEPS[i]))
        times = env.order_coverage.remote_was_first[STEPS[i]];
      firsts.sample(STEPS[i], times > 0);
      `uvm_info("remote_first_summary", $sformatf("%0d times in %s", times,
                                          STEPS[i].name()), UVM_LOW)
    end
  endfunction

  // Local Adapter causes this end, and any other end is an error
  local task start_over();
    env.training_ends.may_fail_trainings = 1;
    end_link();
    env.training_ends.may_fail_trainings = 0;
  endtask
endclass
