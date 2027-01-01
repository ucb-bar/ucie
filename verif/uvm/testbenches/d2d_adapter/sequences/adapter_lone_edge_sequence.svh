// Remote grants our own exit request, so the Adapter waits for nothing
// more. The PHY stops its receive clock just as the receiver closes, but gives
// a single edge from time to time. Each edge ends the silence that would show
// the stopped clock, and moves the signals that cross to that clock by one
// flop. RDI stays in Active for so long that an Adapter that doesn't leave is
// late
//
// Half of the rounds use an exit that the remote requests as the receiver has
// opened for Active. Other rounds have RDI leave before FDI
class adapter_lone_edge_sequence extends adapter_open_request_sequence;
  localparam int unsigned LONE_ROUNDS = 8;

  // More edges than a crossing needs
  localparam int unsigned EDGES = 7;

  // Too short to indicate a stopped clock
  localparam int unsigned SILENCE_LEAST = 50;
  localparam int unsigned SILENCE_MOST = 80;
  localparam int unsigned HOLD_CLOCKS = 1000;

  // Clocks from the answer of the remote until the clock stops. A clock that
  // stopped much earlier has already been detected, and then the Adapter waits
  // for nothing
  localparam int unsigned STOP_MOST = 10;

  // Length of a stop of the transmit clock as for a new rate or phase, and the
  // edges that the crossings to it need before the stop
  localparam int unsigned STOP_CLOCKS = 1000;
  localparam int unsigned EDGES_BEFORE_STOP = 16;
  int unsigned stops_transmit_percent = 50;

  // Set by the test, for exits that only the remote requests
  bit only_answers;

  // The same for the exits in which RDI leaves first
  bit only_follows;

  `uvm_object_utils(adapter_lone_edge_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (!only_answers) situation_log::expect_one("owed_exit_past_lone_edges");
    if (only_follows) begin
      repeat (LONE_ROUNDS) follow_with_lone_edges();
      settle();
      return;
    end
    if (!only_answers) situation_log::expect_one("exit_past_lone_edges");
    situation_log::expect_one("answered_exit_past_lone_edges");
    p_sequencer.partner.exit_wait_clocks = HOLD_CLOCKS;
    repeat (LONE_ROUNDS) begin
      answer_with_lone_edges();
      if (!only_answers) leave_with_lone_edges();
    end
    p_sequencer.partner.exit_wait_clocks = 0;
    if (!only_answers) repeat (LONE_ROUNDS) follow_with_lone_edges();
    settle();
  endtask

  // PHY goes down on its own, and the edges continue as long as FDI is up
  local task follow_with_lone_edges();
    state_status_e target = $urandom_range(1) ? StatusDisabled
                                              : StatusLinkReset;
    clock_reset_vif.receive_clock_runs = 1;
    settle();
    watch_exit();
    fork
      command_phy(target);
    join_none
    wait (rdi_has_left);
    clock_reset_vif.receive_clock_runs = 0;
    if ($urandom_range(99) < stops_transmit_percent)
      fork stop_transmit_clock(); join_none
    while (!fdi_has_left) begin
      wait_clocks($urandom_range(SILENCE_MOST, SILENCE_LEAST));
      if (!fdi_has_left) give_lone_edge();
    end
    clock_reset_vif.receive_clock_runs = 1;
    wait fork;
  endtask

  local task stop_transmit_clock();
    clock_reset_vif.transmit_clock_runs = 1;
    repeat (EDGES_BEFORE_STOP) @(posedge clock_reset_vif.transmit_clock_source);
    repeat (STOP_CLOCKS) begin
      clock_reset_vif.transmit_clock_runs = 0;
      wait_clocks(1);
    end
    clock_reset_vif.transmit_clock_runs = 1;
  endtask

  local task leave_with_lone_edges();
    bit to_disabled = $urandom_range(1);
    clock_reset_vif.receive_clock_runs = 1;
    settle();
    watch_exit();
    listen_anew();
    ask_above(to_disabled ? RequestDisabled : RequestLinkReset);
    wait_for_message(SidebandDirectionFromRemote,
                     to_disabled ? SidebandMsgLinkMgmtAdapter0RspDisable
                                 : SidebandMsgLinkMgmtAdapter0RspLinkReset);
    give_lone_edges();
    wait (rdi_has_left);
    wait fork;
  endtask

  // Remote never grants our request for Active, so FDI is still in Reset
  local task answer_with_lone_edges();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    sideband_msg_e way_down = pick_exit();
    clock_reset_vif.receive_clock_runs = 1;
    settle();
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    take_link_down();
    listen_anew();
    ask_above(RequestActive);
    wait (fdi.status == StatusReset && fdi.wants_receiver);
    slow_phy(HOLD_CLOCKS);
    ask_remote(way_down, 0);
    wait_for_message(SidebandDirectionToRemote,
                     sideband_message_table::get().response_to(way_down));
    fork
      begin
        rdi_has_left = 0;
        fdi_has_left = 0;
        wait (fdi.status inside {StatusLinkReset, StatusDisabled});
        fdi_has_left = 1;
      end
      begin
        wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
        rdi_has_left = 1;
      end
    join_none
    give_lone_edges();
    hurry_phy();
    wait (rdi_has_left);
    p_sequencer.partner.withholds.delete();
    wait fork;
  endtask

  // Continues until FDI is down
  local task give_lone_edges();
    wait_clocks($urandom_range(STOP_MOST));
    clock_reset_vif.receive_clock_runs = 0;
    repeat (EDGES) begin
      wait_clocks($urandom_range(SILENCE_MOST, SILENCE_LEAST));
      if (!fdi_has_left && !rdi_has_left) give_lone_edge();
    end
    wait (fdi_has_left);
    clock_reset_vif.receive_clock_runs = 1;
  endtask

  // Gate only changes while the clock is low
  local task give_lone_edge();
    @(negedge clock_reset_vif.receive_clock_source);
    clock_reset_vif.receive_clock_runs = 1;
    @(posedge clock_reset_vif.receive_clock_source);
    clock_reset_vif.receive_clock_runs = 0;
  endtask
endclass
