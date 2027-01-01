// FDI leaves a wanted number of clocks after RDI has returned from a Retrain.
// The Adapter closes its receiver first, and the Protocol Layer takes a fixed
// time to acknowledge that, so the end of the training can be timed from there
class register_timed_exit_sequence extends register_link_change_sequence;
  // Longer than the return to Active and the widest gap together
  localparam int unsigned CLOSING_CLOCKS = 10;

  // Round without a closed receiver or an exit ends after this
  localparam int unsigned LONGEST_WAIT = 2000;

  // From the close of the receiver to the exit of FDI, one entry for each round
  // so far
  local int unsigned exits[$];

  // From the end of the training to Active, as measured in the last round
  local int unsigned return_clocks = 2;

  `uvm_object_utils(register_timed_exit_sequence)

  function new(string name = "");
    super.new(name);
    only_leaves = 1;
    aims = 1;
  endfunction

  protected virtual function void steady_delays();
    super.steady_delays();
    p_sequencer.fdi_sequencer.cfg.acknowledge_delay.set_range(CLOSING_CLOCKS, CLOSING_CLOCKS);
  endfunction

  // Request that arrives before FDI is in Retrain would close the receiver
  // for both changes at once
  protected virtual task leave_in_retrain();
    clear_log();
    p_sequencer.rdi_sequencer.cfg.holds_training = 1;
    fork
      command_phy(StatusRetrain);
      begin
        wait (p_sequencer.fdi_sequencer.link.status == StatusRetrain);
        ask_remote($urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                                     : SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
        wait_for_closing();
        fork
          measure_exit();
          bring_rdi_back();
        join
      end
    join
    settle();
    look();
  endtask

  local task wait_for_closing();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    bit was_open = 0;
    repeat (LONGEST_WAIT) begin
      if (was_open && !fdi.wants_receiver) return;
      was_open |= fdi.wants_receiver;
      wait_clocks(1);
    end
  endtask

  local task measure_exit();
    int unsigned clocks = 0;
    while (!is_link_down(p_sequencer.fdi_sequencer.link.status) &&
           clocks < LONGEST_WAIT) begin
      wait_clocks(1);
      clocks++;
    end
    exits.push_back(clocks);
  endtask

  // First round has no measurement yet. Later ones use the time of any
  // earlier round, as a delay in one of them may not occur again
  local task bring_rdi_back();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    int unsigned lead = wanted_gap + return_clocks;
    int unsigned aimed_exit = CLOSING_CLOCKS;
    int unsigned clocks = 0;
    if (exits.size() != 0) aimed_exit = exits[$urandom_range(exits.size() - 1)];
    wait_clocks(aimed_exit > lead ? aimed_exit - lead : 0);
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    while (rdi.status == StatusRetrain) begin
      wait_clocks(1);
      clocks++;
    end
    if (rdi.status == StatusActive) return_clocks = clocks;
  endtask
endclass
