// RDI goes down in the middle of a completion, and FDI hasn't answered the
// stall for the remote's request for Disabled. So that request has not been
// accepted, and no answer to it may leave behind the completion
class adapter_untaken_request_sequence extends adapter_waiting_answer_sequence;
  localparam int unsigned UNTAKEN_ROUNDS = 40;

  // In clocks. FDI answers the stall long after RDI has gone down
  localparam int unsigned STALL_ANSWER = 100;

  // For the request to arrive
  localparam int unsigned REQUEST_CLOCKS = 20;

  // From the read on. More reads would leave the clock of the PHY running, and
  // the PHY would lower pl_inband_pres before the completion ends
  localparam int unsigned FAILURE_LEAST = 2;
  localparam int unsigned FAILURE_MOST = 12;

  `uvm_object_utils(adapter_untaken_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    p_sequencer.rdi_sequencer.cfg.gap_delay.set_range(0, 0);
    p_sequencer.rdi_sequencer.cfg.transition_delay.set_range(0, 0);
    p_sequencer.fdi_sequencer.cfg.acknowledge_delay.set_range(STALL_ANSWER,
                                                         STALL_ANSWER);
    settle();
    repeat (UNTAKEN_ROUNDS) play_round("");
    settle();
  endtask

  protected virtual task play_round(string scene);
    fork
      ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
    join_none
    wait_clocks(REQUEST_CLOCKS);
    fork
      read_register();
    join_none
    wait_clocks($urandom_range(FAILURE_MOST, FAILURE_LEAST));
    command_phy(StatusLinkError);
    bring_up();
    wait fork;
  endtask
endclass
