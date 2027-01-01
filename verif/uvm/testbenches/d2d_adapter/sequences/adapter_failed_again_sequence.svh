// RDI has left LinkError while FDI is held in it, as the Protocol Layer still
// holds lp_stallack or lp_rx_active_sts high or raises lp_linkerror for a
// clock. Then RDI enters LinkError again, or the remote has trained the link by
// then and takes it to LinkReset or Disabled
class adapter_failed_again_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 32;
  localparam int unsigned REST_CLOCKS = 40;

  // Clocks until the Protocol Layer releases FDI, once RDI has moved
  localparam int unsigned HOLD_MOST = 60;

  // Clocks before the expected Reset of RDI in which lp_linkerror is requested.
  // It takes up to two of them to show
  localparam int unsigned EARLIEST = 5;

  typedef enum int {HolderStallAnswer, HolderReceiver, HolderLinkError} holder_e;

  // Time that RDI stays in LinkError if FDI requests the exit at once, measured
  // in each round
  local realtime stay;

  held_stall_protocol_driver driver;

  `uvm_object_utils(adapter_failed_again_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config fdi = p_sequencer.fdi_sequencer.cfg;
    expect_scenes();
    slow_phy(0);
    fdi.linkerror_pulse_percent = 100;
    fdi.raises_error_at_once = 1;
    settle();
    repeat (ROUNDS) begin
      wait_clocks($urandom_range(REST_CLOCKS));
      randcase
        1: fail_again(HolderStallAnswer);
        1: fail_again(HolderReceiver);
        2: fail_again(HolderLinkError);
        1: go_down_behind(HolderStallAnswer, StatusLinkReset);
        1: go_down_behind(HolderStallAnswer, StatusDisabled);
        1: go_down_behind(HolderReceiver, StatusLinkReset);
        1: go_down_behind(HolderReceiver, StatusDisabled);
      endcase
      driver.permission.asks_for_active = 1;
      settle();
    end
    hurry_phy();
    settle();
  endtask

  protected virtual function void expect_scenes();
    situation_log::expect_one("failed_again_behind_holder_stall_answer");
    situation_log::expect_one("failed_again_behind_holder_receiver");
    situation_log::expect_one("failed_again_behind_holder_link_error");
    situation_log::expect_one("link_reset_behind_holder_stall_answer");
    situation_log::expect_one("link_reset_behind_holder_receiver");
    situation_log::expect_one("disabled_behind_holder_stall_answer");
    situation_log::expect_one("disabled_behind_holder_receiver");
    situation_log::expect_one("next_link_before_missed_exit");
  endfunction

  local task fail_again(holder_e holder);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    int unsigned lead = $urandom_range(EARLIEST);
    fail_first(holder);
    fork
      begin
        wait_for_reset(holder);

        // Exit was requested in the first LinkError only
        driver.permission.asks_for_active = 0;
        move_phy("failed_again", StatusLinkError, holder);
      end
      if (holder == HolderLinkError) begin
        while (rdi.status == StatusLinkError && $realtime +
               lead * clock_period < rdi.status_since + stay)
          wait_clocks(1);
        raise_link_error();
      end
    join
    let_protocol_go();
  endtask

  // Remote trains the link and takes it down again, all while FDI is held
  local task go_down_behind(holder_e holder, state_status_e goal);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    p_sequencer.rdi_sequencer.cfg.remote_starts_training = 1;
    fail_first(holder);
    wait_for_reset(holder);
    driver.permission.asks_for_active = 0;
    wait (rdi.is_present || rdi.status != StatusReset);
    if (goal == StatusDisabled) move_phy("disabled", goal, holder);
    else move_phy("link_reset", goal, holder);
    if (rdi.status != StatusLinkError && $urandom_range(1)) train_next_link();
    let_protocol_go();
    p_sequencer.rdi_sequencer.cfg.remote_starts_training = 0;
  endtask

  // RDI is back in Reset and the next link trains, and FDI has yet to enter the
  // state of the old one
  local task train_next_link();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;

    // Command for Reset would end at once while the PHY model still has the
    // old state
    wait (rdi.status != StatusReset && !rdi.is_present);
    wait_clocks(1);
    command_phy(StatusReset);
    wait (rdi.status == StatusReset && rdi.is_present ||
          rdi.status == StatusLinkError);
    if (rdi.status == StatusReset &&
        p_sequencer.fdi_sequencer.link.status == StatusLinkError)
      situation_log::note("next_link_before_missed_exit");
  endtask

  // Ends as RDI is about to leave the first LinkError. An Adapter may wait for
  // the answers of the Protocol Layer before it requests that. The PHY then
  // leaves for a reason of its own, like software that clears the error
  protected task fail_first(holder_e holder);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    if (holder == HolderStallAnswer) begin
      driver.hold_answer(1, 1);
      fork stall_from_below(); join_none
      driver.wait_for_stall();
    end
    if (holder == HolderReceiver) driver.hold_answer(0, 1);
    raise_link_error();
    wait (rdi.status == StatusLinkError);
    ask_above(RequestActive);
    if (holder != HolderLinkError) command_phy(StatusReset);
  endtask

  protected task wait_for_reset(holder_e holder);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    realtime failed_at = rdi.status_since;
    wait (rdi.status != StatusLinkError);
    if (holder == HolderLinkError) stay = $realtime - failed_at;
  endtask

  local task let_protocol_go();
    wait_clocks($urandom_range(HOLD_MOST));
    driver.hold_answer(1, 0);
    driver.hold_answer(0, 0);
    wait_clocks(HOLD_MOST);
  endtask

  // Command ends some time after the state has changed, and FDI may have
  // followed by then. So the scene is noted as RDI moves. The Adapter may
  // request LinkError first, and then the command waits for the next link
  local task move_phy(string scene, state_status_e target, holder_e holder);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    bit is_done;
    fork
      begin
        command_phy(target);
        is_done = 1;
      end
      begin
        wait (rdi.status inside {target, StatusLinkError});
        if (rdi.status == target &&
            p_sequencer.fdi_sequencer.link.status == StatusLinkError)
          situation_log::note({scene, "_behind_", holder.name()});
      end
    join_none
    wait (is_done || rdi.status == StatusLinkError);
  endtask

  local task stall_from_below();
    layer_stall_sequence stall =
        layer_stall_sequence::type_id::create("stall");
    stall.start(p_sequencer.rdi_sequencer, this);
  endtask
endclass
