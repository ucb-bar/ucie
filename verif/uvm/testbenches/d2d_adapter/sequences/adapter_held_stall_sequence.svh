// Protocol Layer holds an acknowledged stall for longer than LinkError
// lasts, and a new reason to stall arrives as RDI fails. In other rounds the
// link continues after a stall and fails as that handshake ends
class adapter_held_stall_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 30;
  localparam int unsigned REST_CLOCKS = 200;
  localparam int unsigned USUAL_ANSWER = 10;
  localparam int unsigned SHORT_STAY = 4;
  localparam int unsigned FAILURE_CLOCKS = 60;

  // Maximum distance between the second reason and the failure, in either order
  localparam int unsigned SAME_MOMENT_CLOCKS = 8;

  // Clocks from the end of the stall request until the failure
  localparam int unsigned RELEASE_CLOCKS = 20;

  // As a multiple of the shortest LinkError
  localparam int unsigned HOLD_MOST = 4;

  held_stall_protocol_driver driver;

  `uvm_object_utils(adapter_held_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    situation_log::expect_one("fails_in_held_stall");
    situation_log::expect_one("fails_after_stall");
    settle();
    repeat (ROUNDS) begin
      driver.stall_delay.set_range(0, USUAL_ANSWER);
      phy.transition_delay.set_range(0, $urandom_range(1) ? 0 : SHORT_STAY);
      p_sequencer.fdi_sequencer.cfg.request_delay.set_range(0, SHORT_STAY);
      if ($urandom_range(1)) start_words();
      #($urandom_range(REST_CLOCKS) * 1ns);
      if (p_sequencer.rdi_sequencer.link.status === StatusActive) begin
        if ($urandom_range(1)) fail_in_stall();
        else fail_after_stall();
      end
      ask_for(RequestActive);
      wait (p_sequencer.rdi_sequencer.link.status === StatusActive);
    end
    wait fork;
    driver.stall_delay.set_range(0, USUAL_ANSWER);
    settle();
  endtask

  local task fail_in_stall();
    int unsigned hold =
        $urandom_range(HOLD_MOST * p_sequencer.rdi_sequencer.cfg.linkerror_residency);
    int unsigned failure = $urandom_range(FAILURE_CLOCKS, SAME_MOMENT_CLOCKS);
    int unsigned second = failure - SAME_MOMENT_CLOCKS +
                          $urandom_range(2 * SAME_MOMENT_CLOCKS);
    fork
      give_reason();
    join_none
    wait_for_stall();
    if (!p_sequencer.fdi_sequencer.link.is_leaving) return;
    driver.stall_delay.set_range(hold, hold);
    fork
      begin
        #(failure * 1ns);
        if (p_sequencer.fdi_sequencer.link.is_leaving)
          situation_log::note("fails_in_held_stall");
        fail();
      end
      begin
        #(second * 1ns);
        give_reason();
      end
    join
  endtask

  // Data path opens again just as the link is lost
  local task fail_after_stall();
    layer_stall_sequence stall =
        layer_stall_sequence::type_id::create("stall");
    fork
      stall.start(p_sequencer.rdi_sequencer, this);
    join_none
    wait_for_stall();
    if (!p_sequencer.fdi_sequencer.link.is_leaving) return;
    driver.wait_for_release();
    #($urandom_range(RELEASE_CLOCKS) * 1ns);
    if (p_sequencer.rdi_sequencer.link.status === StatusActive)
      situation_log::note("fails_after_stall");
    fail();
  endtask

  // Not every reason leads to a stall
  local task wait_for_stall();
    fork begin
      fork
        driver.wait_for_stall();
        #(REST_CLOCKS * 1ns);
      join_any
      disable fork;
    end join
  endtask

  local task fail();
    if ($urandom_range(1)) command_phy(StatusLinkError);
    else raise_link_error();
  endtask

  // Reason comes from the Protocol Layer, the PHY or the remote
  local task give_reason();
    layer_stall_sequence stall;
    randcase
      2: ask_for(RequestRetrain);
      1: ask_for(RequestLinkReset);
      1: ask_for(RequestDisabled);
      2: command_phy(StatusRetrain);
      1: command_phy(StatusLinkReset);
      2: begin
        stall = layer_stall_sequence::type_id::create("stall");
        stall.start(p_sequencer.rdi_sequencer, this);
      end
      1: ask_remote(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
      1: ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
    endcase
  endtask

  local task start_words();
    fork
      exchange_words();
    join_none
  endtask

  local task ask_for(state_request_e goal);
    fdi_state_sequence change = fdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.start(p_sequencer.fdi_sequencer, this);
  endtask
endclass
