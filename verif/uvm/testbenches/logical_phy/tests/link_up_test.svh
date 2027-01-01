// Trains to Active with the fastest remote and sends data in both directions
class link_up_test extends logical_phy_base_test;
  localparam int unsigned STATE_TIMEOUT = 48000;
  localparam int unsigned WORDS_FROM_REMOTE = 40;
  localparam int unsigned BURSTS = 4;
  localparam realtime DRAIN_LIMIT = 5us;

  `uvm_component_utils(link_up_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    cfg.state_timeout = STATE_TIMEOUT;
    cfg.maximum_rate = DataRate4Gt;
    cfg.requests_quarter_rate = 0;
    cfg.is_x8 = 0;
    cfg.remote.be_quickest();

    // None of the four affects a good link. Two concern only the PHY, and the
    // design doesn't support any of the features
    {cfg.requests_equalizer, cfg.remote.has_sideband_extensions,
     cfg.skips_clock_check} = 3'(seed);
    cfg.is_receiver_terminated = seed[1] ^ seed[0];
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    exchange_data();
  endtask

  // Retrain follows as well, because some checks apply only to a Retrain
  protected virtual task end_unbroken();
    if (!env.judging.has_link ||
        !cfg.may_fail_trainings && env.judging.breaks_seen == 0) return;
    `uvm_info("final_training", "nothing is broken from here on", UVM_LOW)
    restore_remote_lanes();

    // Local Adapter causes this end
    env.training_ends.may_fail_trainings = 1;
    end_link();
    env.training_ends.may_fail_trainings = 0;
    bring_up_link();
    exchange_data();
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    bring_up_link();
    exchange_data();
  endtask

  protected virtual function void restore_remote_lanes();
    env.remote.messages.spoiler.disarm();
    cfg.remote.repair_percent = 0;
  endfunction

  protected virtual task bring_up_link();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    active.goal = RequestActive;
    active.start(env.adapter.sequencer);
    if (active.final_status != StatusActive)
      `uvm_error("link_never_active", $sformatf("expected Active, actual %s",
                                      active.final_status.name()))
    env.adapter_messages.partner.wait_for_active();
  endtask

  // Remote has to complete the old link before a new one starts
  protected task end_link();
    take_link_down();
    wait (env.remote.status.state == StateReset);
  endtask

  protected task take_link_down();
    layer_link_error_sequence error =
        layer_link_error_sequence::type_id::create("error");
    error.start(env.adapter.sequencer);
  endtask

  // Local Adapter requests Active to take RDI to Reset, and withdraws the
  // request before it would trigger a training
  protected task leave_to_reset();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    rdi_state_sequence rest = rdi_state_sequence::type_id::create("rest");
    active.goal = RequestActive;
    rest.goal = RequestNop;
    rest.takes_back = 1;
    fork
      active.start(env.adapter.sequencer);
    join_none
    wait (rdi_vif.pl_state_sts === StatusReset);
    rest.start(env.adapter.sequencer);
  endtask

  protected task request_local_retrain();
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = RequestRetrain;
    change.start(env.adapter.sequencer);
  endtask

  protected virtual task exchange_data();
    send_both_ways();
    wait_for_arrival();
  endtask

  protected task send_both_ways();
    fork
      env.remote.data_source.send_words(WORDS_FROM_REMOTE);
      repeat (BURSTS) begin
        rdi_data_sequence burst = rdi_data_sequence::type_id::create("burst");
        if (!burst.randomize()) `uvm_fatal("randomize_failed", "burst")
        burst.start(env.adapter.sequencer);
      end
    join
  endtask

  protected task wait_for_arrival();

    // The scoreboard reports data that doesn't arrive within this time
    fork
      begin
        fork
          while (!env.scoreboard.is_empty()) @(control_vif.cb);
          #(DRAIN_LIMIT);
        join_any
        disable fork;
      end
    join
  endtask
endclass
