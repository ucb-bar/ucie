// The Protocol Layer requests LinkReset or Disabled with RDI in Reset, in most
// rounds without a training. No remote has to agree, and RDI has to follow
class adapter_local_exit_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned DELAY_MOST = 100;
  localparam int unsigned START_PERCENT = 30;
  localparam int unsigned DEEPER_PERCENT = 40;

  `uvm_object_utils(adapter_local_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      leave_before_training();
      settle();
      leave_after_link();
      settle();
      p_sequencer.rdi_sequencer.cfg.holds_start = 1;
      clock_reset_vif.apply_reset();
    end
    p_sequencer.rdi_sequencer.cfg.holds_start = 0;
    settle();
  endtask

  // There was no link since the reset. The PHY may start to train at any time
  local task leave_before_training();
    bit starts_early = happens(START_PERCENT);
    wait_a_little();
    fork
      if (starts_early) begin
        wait_a_little();
        p_sequencer.rdi_sequencer.cfg.holds_start = 0;
      end
      leave();
    join
    wait_a_little();
    if (happens(DEEPER_PERCENT)) leave_again();
    wait_a_little();
    p_sequencer.rdi_sequencer.cfg.holds_start = 0;
  endtask

  // Link goes down through LinkReset, so RDI hasn't been in Disabled yet
  local task leave_after_link();
    state_status_e reached;
    request_state(RequestLinkReset, reached);
    wait_a_little();
    leave_again();
  endtask

  local task leave();
    state_request_e goal = $urandom_range(1) ? RequestLinkReset
                                             : RequestDisabled;
    state_status_e reached;
    request_state(goal, reached);
    `uvm_info("local_exit", $sformatf("%s led to %s", goal.name(),
                                      reached.name()), UVM_MEDIUM)
  endtask

  // Request for Active that is withdrawn at once leads back to Reset
  local task leave_again();
    layer_link_status protocol = p_sequencer.fdi_sequencer.link;
    fork
      begin
        state_status_e overtaken;
        request_state(RequestActive, overtaken);
      end
    join_none
    wait (protocol.status == StatusReset);
    leave();
    wait fork;
  endtask

  local task wait_a_little();
    #($urandom_range(DELAY_MOST) * 1ns);
  endtask
endclass
