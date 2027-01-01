// The remote requests an exit, and the PHY begins a stall of its own at about
// the time of our answer. The words of the remote still have to be delivered
//
// Our answer normally follows the stall of FDI, which moves with the transmit
// clock as well. So it always leaves the same few clocks after an edge of that
// clock, and with a slow one the next edge is too late for it. In every other
// round the PHY withholds its credits until such an edge falls into the answer.
// With a single clock the stall can only begin together with a phase of the
// answer
class adapter_stalled_answer_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 32;

  // Our answer is on the pins for one clock. Its delay after the stall of FDI
  // depends on the clocks, so each round corrects the wait by the measured
  // difference
  localparam int WAIT_MOST = 20;
  localparam int FIRST_WAIT = 8;

  // Held answer leaves this many control clocks after take_aim() has ended,
  // and the stall begins in the clock after that. The clocks that a credit and
  // a command take are measured in the earlier rounds
  localparam int LEAD = 24;
  localparam int FIRST_REACTION = 4;

  // Our side has stalled FDI by then, and only waits for the credit
  localparam int unsigned EDGES_TO_STALL = 8;
  localparam int unsigned CLOCKS_TO_STALL = 24;

  // Edge this close to one of the control clock counts as simultaneous with
  // it
  localparam realtime SAME_EDGE = 0.02ns;

  // Set by the test. Both clocks of the PHY then have their edges together, and
  // no stall ever begins between two phases of a packet
  bit keeps_step;

  local bit is_sending;
  local int stall_wait = FIRST_WAIT;
  local int credit_clocks = FIRST_REACTION;
  local int command_clocks = FIRST_REACTION;

  `uvm_object_utils(adapter_stalled_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    string scene = clock_reset_vif.is_separate ? "stall_during_exit_answer"
                                               : "stall_with_exit_answer";
    situation_log::expect_one(scene);
    if (keeps_step && clock_reset_vif.is_separate) move_apart();
    repeat (ROUNDS) play_round("");
    finish_scene(scene);
    settle();
  endtask

  protected virtual task play_round(string scene);
    bit is_held = scene != "" || $urandom_range(1);
    settle();
    if (is_held) spend_credits();
    begin_words();
    if (is_held) stall_held_answer();
    else stall_answer();
    end_words();
  endtask

  // Phases of the two clocks are independent, and their edges only coincide
  // because the simulation starts both at once
  protected task move_apart();
    realtime period = 2 * clock_reset_vif.transmit_half_period;
    if (period > clock_period) period = clock_period;
    clock_reset_vif.shift_transmit_clock(period * $urandom_range(3, 1) / 4);
  endtask

  protected task begin_words();
    is_sending = 1;
    fork send_until_down(); join_none
  endtask

  protected function void end_words();
    is_sending = 0;
  endfunction

  // Remote may continue until our answer reaches it
  local task send_until_down();
    while (is_sending) send_burst(p_sequencer.rdi_sequencer);
  endtask

  // Reason for the stall of the PHY
  protected virtual task move_phy();
    command_phy(StatusRetrain);
  endtask

  // After a stall that began in the held answer
  protected virtual task follow_stall();
  endtask

  protected task let_remote_ask(output sideband_msg_e request);
    request = pick_exit();
    listen_anew();
    slow_phy(0);
    if (!p_sequencer.partner.request_exit(
            request == SidebandMsgLinkMgmtAdapter0ReqDisable
            ? sideband_adapter_partner::ExitToDisabled
            : sideband_adapter_partner::ExitToLinkReset))
      `uvm_error("not_asked", "expected the remote to request an exit")
    wait_for_message(SidebandDirectionFromRemote, request);
  endtask

  // Without a credit our answer waits. The PHY knows its own clocks, so it can
  // return the credit such that one of its edges falls into the answer
  local task stall_held_answer();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    realtime answer_due, seen_at;
    sideband_msg_e request;
    watch_exit();
    let_remote_ask(request);
    repeat (EDGES_TO_STALL) @(posedge clock_reset_vif.transmit_clock_source);
    wait_clocks(CLOCKS_TO_STALL);
    take_aim(answer_due);
    fork
      begin
        wait_clocks(LEAD - credit_clocks);
        let_go();
      end
      begin
        wait_clocks(LEAD - command_clocks);
        move_phy();
      end
      begin
        wait (rdi.asks_for_stall || rdi_has_left);
        seen_at = $realtime;
      end
    join
    hurry_phy();
    follow_stall();
    wait (fdi_has_left);
    correct_aim(answer_due, seen_at);
  endtask

  // Waits until an edge of the transmit clock will fall into the clock after
  // the first phase of the answer. With a single clock every edge is suitable
  local task take_aim(output realtime answer_due);
    realtime period = 2 * clock_reset_vif.transmit_half_period;
    realtime edge_at, distance;
    if (!clock_reset_vif.is_separate) begin
      wait_clocks(1);
      answer_due = $realtime + LEAD * clock_period;
      return;
    end
    @(posedge clock_reset_vif.transmit_clock_source);
    edge_at = $realtime;
    do begin
      wait_clocks(1);
      answer_due = $realtime + LEAD * clock_period;
      distance = edge_at - answer_due;
      while (distance < SAME_EDGE) distance += period;
    end while (distance > clock_period - SAME_EDGE);
  endtask

  // Monitor samples the stall with the control clock after its edge
  local function void correct_aim(realtime answer_due, realtime seen_at);
    sideband_packet packet;
    int clocks_late = int'((seen_at - answer_due) / clock_period) - 1;
    if (clocks_late > 0) command_clocks++;
    if (clocks_late < 0) command_clocks--;
    while (take_heard(packet))
      if (is_exit_answer(packet))
        credit_clocks += int'((packet.start_time - answer_due) / clock_period);
    if (!(command_clocks inside {[0:LEAD]})) command_clocks = FIRST_REACTION;
    if (!(credit_clocks inside {[0:LEAD]})) credit_clocks = FIRST_REACTION;
  endfunction

  local function bit is_exit_answer(sideband_packet packet);
    return packet.direction == SidebandDirectionToRemote && !packet.is_stall() &&
           packet.message inside {SidebandMsgLinkMgmtAdapter0RspLinkReset,
                                  SidebandMsgLinkMgmtAdapter0RspDisable};
  endfunction

  local task stall_answer();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    realtime stalled_at;
    sideband_msg_e request;

    // RDI may be the first to go down. Then it retrains only on the next link,
    // and FDI has been down and up again by then
    watch_exit();
    let_remote_ask(request);
    wait (fdi.asks_for_stall || is_link_down(fdi.status));
    wait_clocks(stall_wait);
    fork
      move_phy();
      begin
        wait (rdi.asks_for_stall || rdi_has_left);
        stalled_at = $realtime;
      end
    join
    hurry_phy();
    wait (fdi_has_left);
    correct_wait(stalled_at);
  endtask

  // One clock in either direction, as the pins and the testbench differ by a
  // part of a clock
  local function void correct_wait(realtime stalled_at);
    sideband_packet packet;
    while (take_heard(packet))
      if (is_exit_answer(packet))
        stall_wait -= int'((stalled_at - packet.start_time) / clock_period) - 1;
    stall_wait += int'($urandom_range(2)) - 1;
    if (!(stall_wait inside {[0:WAIT_MOST]})) stall_wait = FIRST_WAIT;
  endfunction
endclass
