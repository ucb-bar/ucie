// Software requests a repair in the next Retrain cycle, at any time around one
// that works or fails, and reads Busy until the next one has ended
class register_link_test_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned REQUEST_FIRST_PERCENT = 50;
  localparam int unsigned FAILS_PERCENT = 60;
  localparam int unsigned AGAIN_PERCENT = 70;
  localparam int unsigned LOOKS_MOST = 3;
  localparam int unsigned WAIT_MOST = 60;
  localparam int unsigned LONG_RESET_CLOCKS = 200;

  localparam int unsigned ENDS_PERCENT = 60;
  localparam int unsigned LONG_ERROR_CLOCKS = 2000;

  // More than the PHY model needs to reach LINKSPEED and pass through it
  localparam int unsigned LINKSPEED_CLOCKS = 120;

  // Between two requests, for the first one to show
  localparam int unsigned SHOWN_CLOCKS = 20;

  localparam int unsigned SWEEPS = 6;
  localparam int unsigned AROUND_ENTRY = 60;
  localparam int unsigned AROUND_FAILURE = 50;

  // Set by a test that needs an attempt of the PHY that ends in each Retrain
  bit tries_each_time;

  local virtual training_state_if training_state_vif;

  `uvm_object_utils(register_link_test_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (!uvm_config_db #(virtual training_state_if)::get(
            null, "", "training_states", training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
    expect_reset_with("repair_waiting");
    expect_reset_with("repair_tried");
    situation_log::expect_one("repair_requested_in_controller_reset");
    situation_log::expect_one("sb_init_fails_with_repair_waiting");
    situation_log::expect_one("repair_requested_in_phy_retrain");
    situation_log::expect_one("repair_tried_until_long_link_error");
    situation_log::expect_one("repair_requested_as_first_ends");
    situation_log::expect_one("repair_requested_in_last_clock");
    situation_log::expect_one("repair_requested_clock_before_last");
    repeat (ROUNDS) begin
      settle();
      if ($urandom_range(1)) reset_with_request($urandom_range(1));
      if ($urandom_range(1)) ask_in_reset();
      look();
      if (tries_each_time || happens(REQUEST_FIRST_PERCENT)) ask_for_repair();
      retrain_once();
      settle();
      look();
    end
    ask_in_retrain(1);
    ask_in_retrain(0);
    ask_before_failure();
    ask_too_late();
    ask_before_long_error();
    ask_as_first_ends();
    ask_at_entry(RetrainEntryWithWrite);
    ask_at_entry(RetrainEntryAfterWrite);
    repeat (SWEEPS) ask_around_entry();
    repeat (SWEEPS) ask_around_failure();
    take_link_down();
    ask_twice();
    settle();
    command_phy(StatusRetrain);
    settle();
    look();
  endtask

  // Repair that wasn't tried yet is still requested after the reset, and one
  // that is being tried has ended
  local task reset_with_request(bit is_tried);
    ask_for_repair();
    if (is_tried) begin
      p_sequencer.rdi_sequencer.cfg.holds_training = 1;
      command_phy(StatusRetrain);
      wait (training_state_vif.state == MainStatePhyRetrain);
      wait_clocks(SHOWN_CLOCKS);
    end
    reset_controller(is_tried ? "repair_tried" : "repair_waiting");
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    look();
    settle();
  endtask

  // Registers still accept the request, and the next Retrain tries it
  local task ask_in_reset();
    fork
      clock_reset_vif.apply_controller_reset(LONG_RESET_CLOCKS);
      begin
        wait_clocks($urandom_range(LONG_RESET_CLOCKS / 2, SHOWN_CLOCKS));
        situation_log::note("repair_requested_in_controller_reset");
        ask_for_repair();
      end
    join
    look();
    settle();
    look();
    retrain_once();
    settle();
    look();
  endtask

  // PHY accepts the first one at its start or is past that point, and stays
  // in the Retrain until software has sent its request
  local task ask_in_retrain(bit at_once);
    settle();
    command_phy(StatusRetrain);
    settle();
    p_sequencer.rdi_sequencer.cfg.holds_training = 1;
    command_phy(StatusRetrain);
    wait (training_state_vif.state == MainStatePhyRetrain);
    if (at_once) ask_for_repair();
    else begin
      wait (training_state_vif.state == MainStateMbTrain);
      wait_clocks(SHOWN_CLOCKS);
      ask_twice();
    end
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    settle();
    look();
  endtask

  // Next training times out before the PHY could have read the request, and
  // the one after it works
  local task ask_before_failure();
    settle();
    retrain_with(LinkSpeedWorks);
    ask_for_repair();
    fork
      begin
        training_state_vif.fail_state(MainStateSbInit);
        situation_log::note("sb_init_fails_with_repair_waiting");
      end
      begin
        take_link_down();
        settle();
      end
    join
    look();
    retrain_with(LinkSpeedWorks);
    look();
  endtask

  // Errors in LINKSPEED let the link continue without another check of the
  // request
  local task ask_too_late();
    settle();
    hold_retrain(LinkSpeedHasErrors);
    wait (training_state_vif.state == MainStatePhyRetrain);
    ask_for_repair();
    situation_log::note("repair_requested_in_phy_retrain");
    let_retrain_go();
    look();
    retrain_with(LinkSpeedWorks);
    look();
  endtask

  // Retrain that accepted the request ends in an error of either side, and
  // RDI stays in LinkError for long. The attempt has still ended
  local task ask_before_long_error();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual = phy.linkerror_residency;
    settle();
    ask_for_repair();
    hold_retrain(LinkSpeedHasErrors);
    wait (training_state_vif.state == MainStateMbTrain);
    wait_clocks($urandom_range(WAIT_MOST));
    phy.linkerror_residency = LONG_ERROR_CLOCKS;
    if ($urandom_range(1)) command_phy(StatusLinkError);
    else raise_link_error();
    wait (training_state_vif.state == MainStateTrainError);
    wait_clocks(SHOWN_CLOCKS);
    repeat (LOOKS_MOST) look();
    if (training_state_vif.state == MainStateTrainError)
      situation_log::note("repair_tried_until_long_link_error");
    phy.linkerror_residency = usual;
    let_retrain_go();
    look();
  endtask

  // LINKSPEED clears the first request in the clock that accepts the second one
  local task ask_as_first_ends();
    settle();
    ask_for_repair();
    hold_retrain(LinkSpeedWithWrite);
    wait (training_state_vif.state == MainStateMbTrain);
    wait_clocks(LINKSPEED_CLOCKS);
    ask_for_other_repair();
    situation_log::note("repair_requested_as_first_ends");
    wait_clocks(SHOWN_CLOCKS);
    look();
    let_retrain_go();
    look();
    retrain_with(LinkSpeedWorks);
    look();
  endtask

  // Write that reaches the registers in the clock of the entry is too late
  // for this Retrain, and is a change that LINKSPEED finds
  local task ask_at_entry(retrain_entry_e moment);
    settle();
    training_state_vif.retrain_entry = moment;
    hold_retrain(LinkSpeedHasErrors);
    wait (p_sequencer.rdi_sequencer.link.status === StatusRetrain);
    wait_clocks(SHOWN_CLOCKS);
    situation_log::note(moment == RetrainEntryWithWrite
                            ? "repair_requested_in_last_clock"
                            : "repair_requested_clock_before_last");
    ask_for_other_repair();
    training_state_vif.retrain_entry = RetrainEntryAtOnce;
    wait (training_state_vif.state == MainStateMbTrain);
    wait_clocks(SHOWN_CLOCKS);
    look();
    let_retrain_go();
    look();
    retrain_with(LinkSpeedWorks);
    look();
  endtask

  // From well before the entry on, so the PHY may accept the request in this
  // Retrain or not
  local task ask_around_entry();
    settle();
    fork
      command_phy(StatusRetrain);
      begin
        wait_clocks($urandom_range(AROUND_ENTRY));
        ask_for_repair();
      end
    join
    settle();
    look();
  endtask

  // Software sends another request while RDI has just left the Retrain that
  // tries its first one, so the PHY itself is still in it
  local task ask_around_failure();
    word_t data = 1 << LINK_TEST_START | 1 << LINK_TEST_REPAIR;
    settle();
    ask_for_repair();
    training_state_vif.held_state = MainStatePhyRetrain;
    training_state_vif.holds_state = 1;
    p_sequencer.rdi_sequencer.cfg.holds_training = 1;
    command_phy(StatusRetrain);
    wait (training_state_vif.state == MainStatePhyRetrain);
    wait_clocks(SHOWN_CLOCKS);
    fork
      command_phy(StatusLinkError);
      begin
        wait_clocks($urandom_range(AROUND_FAILURE));
        access(1, model.link_test_control.get_address(), data);
      end
    join
    training_state_vif.holds_state = 0;
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    settle();
    look();
  endtask

  local task hold_retrain(linkspeed_e result);
    training_state_vif.linkspeed = result;
    p_sequencer.rdi_sequencer.cfg.holds_training = 1;
    command_phy(StatusRetrain);
  endtask

  local task let_retrain_go();
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    settle();
    training_state_vif.linkspeed = LinkSpeedAny;
  endtask

  // Long enough for LINKSPEED to give its result
  local task retrain_with(linkspeed_e result);
    hold_retrain(result);
    wait (training_state_vif.state == MainStateMbTrain);
    wait_clocks(LINKSPEED_CLOCKS);
    let_retrain_go();
  endtask

  local task ask_for_other_repair();
    word_t data;
    access(0, model.link_test_control.get_address(), data);
    data ^= 1 << LINK_TEST_REPAIR | $urandom() & LINK_TEST_FIELDS;
    data |= 1 << LINK_TEST_START;
    access(1, model.link_test_control.get_address(), data);
  endtask

  local task ask_twice();
    ask_for_repair();
    wait_clocks(SHOWN_CLOCKS);
    ask_for_repair();
  endtask

  local task retrain_once();
    bit ends = tries_each_time || happens(ENDS_PERCENT);
    training_state_vif.linkspeed = ends ? LinkSpeedWorks : LinkSpeedAny;
    p_sequencer.rdi_sequencer.cfg.holds_training = ends;
    command_phy(StatusRetrain);
    wait (p_sequencer.rdi_sequencer.link.status === StatusRetrain);
    wait_clocks($urandom_range(WAIT_MOST));
    if (ends) begin
      wait (training_state_vif.state != MainStatePhyRetrain);
      wait_clocks(LINKSPEED_CLOCKS);
      look();
    end
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    if (happens(FAILS_PERCENT)) begin
      take_link_down();
      if ($urandom_range(1)) look();
    end
    if (happens(AGAIN_PERCENT)) ask_for_repair();
    if (happens(AGAIN_PERCENT)) ask_for_repair();
    training_state_vif.linkspeed = LinkSpeedAny;
  endtask

  // The other fields stay unchanged if only the lowest byte is written
  local task ask_for_repair();
    word_t data = $urandom() | 1 << LINK_TEST_START;
    access(1, model.link_test_control.get_address(), data,
           $urandom_range(1) ? '1 : 1);
    look();
  endtask

  // Checkers compare each read
  local task look();
    repeat ($urandom_range(LOOKS_MOST, 1)) begin
      word_t data;
      wait_clocks($urandom_range(WAIT_MOST));
      access(0, model.link_test_status.get_address(), data);
      access(0, model.link_test_control.get_address(), data);
    end
  endtask
endclass
