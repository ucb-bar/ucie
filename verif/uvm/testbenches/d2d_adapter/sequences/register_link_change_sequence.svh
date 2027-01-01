// Link retrains repeatedly and loses speed or Lanes, or regains its Lanes.
// Software reads Link Status after each time and clears some changes. In some
// rounds the remote requests an exit while the link trains, so that FDI is
// already down as RDI returns with a lower speed
class register_link_change_sequence extends register_base_sequence;
  localparam int unsigned LINKS = 8;
  localparam int unsigned RETRAINS = 5;
  localparam int unsigned CLEARS_PERCENT = 60;
  localparam int unsigned LEAVES_PERCENT = 75;

  // Longer than the checker waits for a bit
  localparam int unsigned SETTLED_CLOCKS = 150;

  // After the start of the Retrain
  localparam int unsigned ASKED_WITHIN = 12;

  // Adapter closes its receiver before FDI leaves, and RDI often returns in
  // the few clocks between the two. In the other rounds it returns at any time
  // around them
  localparam int unsigned CLOSES_WITHIN = 40;
  localparam int unsigned CLOSE_PERCENT = 70;
  localparam int unsigned BACK_AT_ONCE = 3;
  localparam int unsigned BACK_WITHIN = 30;

  // Rounds, first and longest wait of a run that aims
  localparam int unsigned AIMED_LINKS = 24;
  localparam int AIM_FIRST = 20;
  localparam int AIM_MOST = 200;

  // Set by the test, for rounds that only end a link
  bit only_leaves;

  // Set as well, FDI should leave this many clocks after RDI has returned. The
  // time that both take depends on the clocks, so each round uses the
  // measurement of the last one
  bit aims;
  int unsigned wanted_gap;
  local int aim = AIM_FIRST;

  `uvm_object_utils(register_link_change_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (aims) steady_delays();
    repeat (aims ? AIMED_LINKS : LINKS) begin
      settle();
      if (!only_leaves) look();
      repeat (only_leaves ? 0 : RETRAINS) begin
        command_phy(StatusRetrain);
        settle();
        look();
      end
      if (only_leaves || happens(LEAVES_PERCENT)) leave_in_retrain();
      take_link_down();
    end
    settle();
    look();
  endtask

  // Measurement of one round is only valid for the next if both take equally
  // long
  protected virtual function void steady_delays();
    layer_config layers[] = '{p_sequencer.rdi_sequencer.cfg, p_sequencer.fdi_sequencer.cfg};
    foreach (layers[i]) begin
      layers[i].acknowledge_delay.set_range(1, 1);
      layers[i].request_delay.set_range(1, 1);
      layers[i].transition_delay.set_range(1, 1);
      layers[i].training_delay.set_range(1, 1);
    end
  endfunction

  protected virtual task leave_in_retrain();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    clear_log();
    phy.holds_training = 1;
    fork
      command_phy(StatusRetrain);
      begin
        wait (p_sequencer.rdi_sequencer.link.status == StatusRetrain);
        wait_clocks($urandom_range(ASKED_WITHIN));
        ask_remote($urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                                     : SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
        if (aims) wait_clocks(aim);
        else if (happens(CLOSE_PERCENT)) wait_for_close();
        else wait_clocks($urandom_range(BACK_WITHIN));
        phy.holds_training = 0;
      end
      if (aims) learn_gap();
    join
    settle();
    look();
  endtask

  // Too short a gap means that RDI returned too late
  local task learn_gap();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    int gap = 0;
    wait (rdi.status == StatusRetrain);
    while (rdi.status == StatusRetrain) begin
      wait_clocks(1);
      if (is_link_down(fdi.status)) gap--;
    end
    while (gap >= 0 && !is_link_down(fdi.status) && gap < AIM_MOST) begin
      wait_clocks(1);
      gap++;
    end
    if (gap > int'(wanted_gap)) aim += (gap - int'(wanted_gap) + 1) / 2;
    if (gap < int'(wanted_gap)) aim -= (int'(wanted_gap) - gap + 1) / 2;
    if (aim < 0) aim = 0;
    if (aim > AIM_MOST) aim = AIM_MOST;
  endtask

  // Receiver opens for a moment as FDI enters Retrain
  local task wait_for_close();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    fork begin
      fork
        begin
          wait (fdi.status == StatusRetrain && fdi.wants_receiver);
          wait (!fdi.wants_receiver);
        end
        wait_clocks(CLOSES_WITHIN);
      join_any
      disable fork;
    end join
    wait_clocks($urandom_range(BACK_AT_ONCE));
  endtask

  // Leaves the next change as the only one in the log
  protected task clear_log();
    word_t data = 1 << LINK_STATUS_CHANGED | 1 << BANDWIDTH_CHANGED;
    access(1, model.link_status.get_address(), data);
    wait_clocks(SETTLED_CLOCKS);
  endtask

  protected task look();
    word_t data;
    wait_clocks(SETTLED_CLOCKS);
    access(0, model.link_status.get_address(), data);
    if (!happens(CLEARS_PERCENT)) return;
    access(1, model.link_status.get_address(), data);
    wait_clocks(SETTLED_CLOCKS);
    access(0, model.link_status.get_address(), data);
  endtask
endclass
