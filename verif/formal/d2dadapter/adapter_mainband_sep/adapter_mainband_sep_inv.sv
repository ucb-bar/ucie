// Proof helpers for the crossings. None is a rule of the spec, and each is
// proven itself. This is the only file that uses names from inside the block,
// all of them through its binds. The helpers have no clock, as they hold in
// every time step for any clock edge.

// Level that crosses to the other clock, with an echo back. The level changes
// only once the echo has arrived, so at most one change is in flight.
module level_round_inv #(
  // Edges until the far end has followed, or has followed a rise
  parameter int FOLLOWS = 4,
  parameter bit RISES_ONLY = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic to_clk,
  input logic to_rst,
  input logic cmd,
  input logic there_1,
  input logic there_2,
  input logic there_3,
  input logic echo,
  input logic back_1,
  input logic back_2,
  input logic back_3,
  input logic desired,

  // Turns of the checker, as counted in adapter_mainband
  input logic asked,
  input logic done
);

  // Values that each first flop may hold, from one or two edges ago
  logic there_new, there_old, back_new, back_old;
  always_ff @(posedge to_clk or posedge to_rst) begin
    if (to_rst) {there_new, there_old} <= '0;
    else {there_new, there_old} <= {cmd, there_new};
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {back_new, back_old} <= '0;
    else {back_new, back_old} <= {echo, back_new};
  end

  wire [11:0] way = {cmd, there_new, there_1, there_old, there_2, there_3,
    echo, back_new, back_1, back_old, back_2, back_3};

  assert_adapter_mainband_inv_one_change_in_synchronizer: assert property (
    disable iff (rst)
    $countones(way[11:1] ^ way[10:0]) <= 1);

  // Turns since the level changed, and the edges of the other clock that they
  // stand for
  logic cmd_q, desired_q;
  logic [5:0] age, waits;
  wire turn = asked == done;
  wire [5:0] age_now = cmd != cmd_q ? '0 : age;
  wire [5:0] edges = age_now == '0 ? '0 : age_now - 6'd1 + 6'(turn);
  wire settled = back_3 == cmd;
  wire judged = cmd || !RISES_ONLY;
  wire arrived = settled && cmd == desired;
  wire [5:0] waits_now = desired != desired_q ? '0 : waits;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {cmd_q, desired_q, age, waits} <= '0;
    end else begin
      cmd_q <= cmd;
      desired_q <= desired;
      age <= age_now + 6'(turn && age_now != '1);
      waits <= arrived ? '0 : waits_now + 6'(turn && waits_now != '1);
    end
  end

  // No turn completes while the far side is in reset
  assert_adapter_mainband_inv_no_edges_counted_in_far_reset: assert property (
    disable iff (rst)
    !to_rst || !done && edges == '0 && (asked || age == '0));

  assert_adapter_mainband_inv_command_there_after_edges: assert property (
    disable iff (rst)
    (edges < 6'd1 || there_new == cmd) &&
    (edges < 6'd2 || there_old == cmd && there_1 == cmd) &&
    (edges < 6'd3 || there_2 == cmd) && (edges < 6'd4 || there_3 == cmd));

  assert_adapter_mainband_inv_echo_matches_command_when_judged: assert property (
    disable iff (rst)
    edges >= 6'(FOLLOWS) && judged |-> echo == cmd);

  assert_adapter_mainband_inv_command_back_in_time: assert property (
    disable iff (rst)
    !judged ||
    (age_now < 6'(FOLLOWS + 2) || back_new == cmd) &&
    (age_now < 6'(FOLLOWS + 3) || back_old == cmd && back_1 == cmd) &&
    (age_now < 6'(FOLLOWS + 4) || back_2 == cmd) &&
    (age_now < 6'(FOLLOWS + 5) || settled));

  // New request waits for the last change, and then for its own
  if (!RISES_ONLY) begin : g_waits
    assert_adapter_mainband_inv_level_settles_in_time: assert property (
      disable iff (rst)
      arrived || waits_now <= (cmd == desired ? 6'(FOLLOWS + 6) + age_now :
        settled ? 6'(FOLLOWS + 5) : age_now));
  end

endmodule

// Receive gate together with the clock watch. A sign of the watch that
// starts after a change of the gate passes as many flops as the change does, so
// after the second sign all copies have followed.
module rx_gate_inv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
#(
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS == 1 ? 1 : $clog2(BEATS)
) (
  input logic clk,
  input logic rst,
  input logic rx_clk,
  input logic rx_rst,

  // Round trip of the clock watch
  input logic flip,
  input logic flip_1,
  input logic flip_2,
  input logic flip_3,
  input logic sign_1,
  input logic sign_2,
  input logic sign_3,
  input logic sign_q,

  // Receive gate
  input logic active,
  input logic active_q,
  input logic parked,
  input logic parked_shut,
  input logic cleared,
  input logic [2:0] waited,
  input logic [1:0] signs,
  input logic want,
  input logic [9:0] quiet,
  input logic clock_parked,
  input logic late_1,
  input logic late_2,
  input logic late_3,
  input logic echo_1,
  input logic echo_2,
  input logic echo_3,

  // End of a flit after the gate has shut
  input logic is_flit,
  input logic open,
  input logic failed,

  // State of the path in use and of the checker
  input logic fails,
  input logic seen_lost,
  input logic [3:0] seen_was_open,
  input logic cancel,
  input logic busy,
  input logic busy_1,
  input logic busy_2,
  input logic busy_3,

  // High within a flit, with its copies on the control clock
  input logic is_open_1,
  input logic is_open_2,
  input logic is_open_3,
  input logic opens_on,

  // Control clocks without an edge since the open flit was detected there
  input logic [9:0] open_quiet,

  // RDI has left Active with the gate shut
  input logic gone,
  input logic gone_1,
  input logic gone_2,
  input logic gone_3,

  // Timer of a flit that continues with the gate shut
  input logic goes_on,
  input logic [23:0] goes_for,
  input logic [23:0] timeout,
  input logic [23:0] timeout_q,
  input logic rdi_valid,

  // Counters of the checker
  input logic [12:0] seen_wait,
  input logic [BEAT_W-1:0] seen_place,
  input logic [BEAT_W-1:0] seen_now,
  input logic seen_closed,
  input logic [5:0] seen_silent,
  input logic seen_gone,
  input logic seen_left,
  input logic [12:0] unknown_for,
  input logic [24:0] word_late,
  input logic [24:0] error_late,
  input logic [24:0] rest_for,
  input logic [4:0] waited_lately,
  input logic keeps_whole,
  input logic [9:0] rx_idle,

  // Edge since the last control clock
  input logic rx_moves,

  // Number of edges since then, in the checker and in the clock model
  input logic [3:0] edges_now,
  input logic [3:0] edges_model,

  // Open flit with the clock stopped, and its report
  input logic waits,
  input logic word_q,
  input logic error_q,
  input logic word_due,
  input logic error_due,
  input logic [9:0] word_for,
  input logic [9:0] error_for,
  input logic word_told,
  input logic error_told,
  input logic word_rests,
  input logic error_rests
);

  // With a whole flit in each beat there is no position to count
  logic [BEAT_W-1:0] place;
  logic is_open;
  if (BEATS > 1) begin : g_place
    assign place = D2DMainbandModule.rx.place;
    assign is_open = D2DMainbandModule.flitIsOpen;
  end else assign {place, is_open} = '0;

  // The watch reports a clock as parked after three times serRatio, and the
  // gate takes a few more clocks to act on it
  localparam int QUIET = 3 * SER_RATIO;
  localparam int ROUND = QUIET + 8;
  localparam int WORD_CLOCKS = (3 * SER_RATIO - 9) / 5 - 2;

  logic flip_new, flip_old, sign_new, sign_old;
  logic late_new, late_old, echo_new, echo_old, busy_new, busy_old;
  logic is_open_new, is_open_old, gone_new, gone_old;
  always_ff @(posedge rx_clk or posedge rx_rst or posedge cleared) begin
    if (rx_rst || cleared) {gone_new, gone_old} <= '0;
    else {gone_new, gone_old} <= {gone, gone_new};
  end
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) begin
      {flip_new, flip_old, late_new, late_old} <= '0;
    end else begin
      {flip_new, flip_old, late_new, late_old} <=
        {sign_3, flip_new, active, late_new};
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {sign_new, sign_old, echo_new, echo_old, busy_new, busy_old} <= '0;
      {is_open_new, is_open_old} <= '0;
    end else begin
      {sign_new, sign_old, echo_new, echo_old, busy_new, busy_old} <=
        {flip, sign_new, late_3, echo_new, busy, busy_new};
      {is_open_new, is_open_old} <= {is_open, is_open_new};
    end
  end

  wire [11:0] way = {flip, sign_new, sign_1, sign_old, sign_2, sign_3,
    flip_new, flip_1, flip_old, flip_2, flip_3, !flip};
  wire moved = active != active_q;
  wire change = sign_3 != sign_q;

  // Part of the round trip that the second sign has completed
  wire second = !moved &&
    (signs == 2'd1 && !change || signs == 2'd0 && change);
  wire first_seen = !moved && signs == 2'd1 && change;
  wire settled = !moved && signs == 2'd2;
  wire flipped = flip != sign_3;
  wire [4:0] late = {late_new, late_1, late_old, late_2, late_3};
  wire [4:0] echoes = {echo_new, echo_1, echo_old, echo_2, echo_3};

  // Change enters at the source end, and the old value remains at the far end
  function automatic logic comes(input logic [9:0] a);
    return (a & ~{1'b1, a[9:1]}) == '0;
  endfunction
  wire [9:0] all = {late, echoes};
  wire off = !active && (parked || !echo_3);
  wire shuts = !active && !cleared && !moved;

  // Clocks since the last change of the gate, and signs of the clock watch in
  // that time
  logic [2:0] rounds;
  logic [12:0] since_move, wait_age;

  // Same counts from the point where no flit is open, if that is later
  logic [2:0] end_rounds;
  logic [12:0] since_end;
  wire in_flit = place != 0;

  // Clocks without a sign after the park timeout
  logic [3:0] over, end_over;
  wire [12:0] moved_for = moved ? '0 : since_move;
  wire rests = quiet == 10'(QUIET) && !change;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {rounds, end_rounds} <= '0;
      {since_move, since_end, wait_age} <= '0;
      {over, end_over} <= '0;
    end else begin
      over <= rests ? over + 4'(over != '1) : '0;
      end_over <= rests && !in_flit && !moved ?
        end_over + 4'(end_over != '1) : '0;
      rounds <= moved ? '0 : rounds + 3'(change && rounds != '1);
      end_rounds <= moved || in_flit ? '0 :
        end_rounds + 3'(change && end_rounds != '1);
      since_move <= moved ? 13'd1 : since_move + 13'(since_move != '1);
      since_end <= moved || in_flit ? 13'd1 :
        since_end + 13'(since_end != '1);
      wait_age <= want || cleared || in_flit ? '0 :
        wait_age + 13'(wait_age != '1);
    end
  end

  // Edges of the receive clock since the gate has shut. The verdict takes the
  // first one.
  logic [4:0] tail_edges;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) tail_edges <= '0;
    else if (open || opens_on) tail_edges <= '0;
    else tail_edges <= tail_edges + 5'(tail_edges != '1);
  end

  // Each round takes at least four edges
  wire [2:0] round_edges = flipped ? 3'd4 : flip_3 == sign_3 ? 3'd3 :
    flip_2 == sign_3 ? 3'd2 : flip_new == sign_3 ? 3'd1 : 3'd0;
  localparam int ROUNDS = 3;
  wire [2:0] rounds_now = end_rounds + 3'(change && end_rounds != '1);

  // Table, as a multiplier would be excluded from the proof
  function automatic logic [12:0] time_of(input logic [2:0] n);
    return n == 0 ? 13'd1 : n == 1 ? 13'(ROUND + 1) :
      n == 2 ? 13'(2 * ROUND + 1) : 13'(3 * ROUND + 1);
  endfunction

  default disable iff (rst);

  assert_adapter_mainband_inv_clock_watch_has_one_change: assert property (
      $countones(way[11:1] ^ way[10:0]) == 1 &&
      (!change || sign_new == sign_3)
  );

  assert_adapter_mainband_inv_seen_edges_match_rounds: assert property (
      3'(signs) == (rounds > 3'd2 ? 3'd2 : rounds)
  );

  // Copies on the receive clock
  assert_adapter_mainband_inv_gate_copy_new_current_after_flip: assert property
      (
      second && flip_new == sign_3 |-> late_new == active
  );

  assert_adapter_mainband_inv_gate_copy_old_current_after_flip: assert property
      (
      second && flip_old == sign_3 |-> late_old == active
  );

  assert_adapter_mainband_inv_gate_copy_1_current_after_flip: assert property (
      second && flip_2 == sign_3 |-> late_1 == active
  );

  assert_adapter_mainband_inv_gate_copy_2_current_after_flip: assert property (
      second && flip_3 == sign_3 |-> late_2 == active
  );

  assert_adapter_mainband_inv_copies_current_after_two_flips: assert property (
    second && flipped |->
    late_new == active && late_old == active && late_1 == active &&
    late_2 == active && late_3 == active);

  assert_adapter_mainband_inv_gate_copies_current_when_settled: assert property (
    first_seen || settled |->
    late_new == active && late_old == active && late_1 == active &&
    late_2 == active && late_3 == active);

  // Receive domain is reported as stopped only if the level of the shut
  // gate could still be in flight to it
  assert_adapter_mainband_inv_parked_shut_flag_consistent: assert property (
    (parked_shut |-> !active) and
    (!active && parked && !parked_shut |-> late == '0 && echoes == '0));

  // Cleared gate can't open again without a request
  assert_adapter_mainband_inv_cleared_only_when_shut: assert property (
    cleared |-> !active);

  assert_adapter_mainband_inv_cleared_only_with_copies_low: assert property (
    cleared |->
    parked || late == '0);

  // Gate is requested only after it was reported as shut, and then opens at
  // once
  assert_adapter_mainband_inv_wanted_gate_is_cleared_or_active: assert property (
    want |-> cleared || active);

  assert_adapter_mainband_inv_cleared_only_with_echo_low: assert property (
    cleared |->
    parked || echoes == '0);

  // Echo after the second sign
  assert_adapter_mainband_inv_echo_copies_current_after_flip: assert property (
    second && flipped |->
    (sign_new == sign_3 || echo_new == active) &&
    (sign_old == sign_3 || echo_old == active) &&
    (sign_2 == sign_3 || echo_1 == active));

  assert_adapter_mainband_inv_echo_current_at_first_edge: assert property (
    first_seen |->
    echo_new == active && echo_1 == active && echo_old == active &&
    echo_2 == active);

  assert_adapter_mainband_inv_echo_copies_current_when_settled: assert property (
    settled |-> echoes == {5{active}});

  assert_adapter_mainband_inv_active_reaches_stages_in_time: assert property (
    active && !parked |-> comes(all));

  assert_adapter_mainband_inv_inactive_reaches_stages_in_time: assert property (
    !active && !parked |-> comes(~all));

  // Flit that has started when the gate shuts is detected while the gate
  // waits
  assert_adapter_mainband_inv_not_open_once_off: assert property (
    off |-> !open);

  assert_adapter_mainband_inv_busy_only_in_flit_or_cancel: assert property (
    busy |-> place != 0 || cancel);

  assert_adapter_mainband_inv_busy_seen_before_wait_ends: assert property (
    off && !cleared && busy |->
    (waited < 3'd1 || busy_new) &&
    (waited < 3'd2 || busy_old && busy_1) &&
    (waited < 3'd3 || busy_2) && (waited < 3'd4 || busy_3));

  assert_adapter_mainband_inv_wait_count_in_range: assert property (
    waited <= 3'd4);

  // Time bounds
  assert_adapter_mainband_inv_idle_time_bounded: assert property (
    quiet <= 10'(QUIET) &&
    (!clock_parked || parked || quiet == 10'(QUIET)));

  assert_adapter_mainband_inv_time_after_idle_bounded: assert property (
      (over == '0 || quiet == 10'(QUIET)) && (over < 4'd1 || clock_parked) &&
      (over < 4'd2 || parked) &&
      (active || cleared || over < 4'd3 || waited == 3'd4 ||
       4'(waited) + 4'd2 >= over || 13'(waited) + 13'd1 >= moved_for)
  );

  // Gate that opened with the clock stopped may have waited for a long time,
  // so an open gate is checked only until it has settled
  assert_adapter_mainband_inv_gate_change_time_bounded: assert property (
      active && !moved && !parked && signs != 2'd2 |->
      moved_for <= time_of(rounds) + quiet + over
  );

  assert_adapter_mainband_inv_rounds_since_flit_end_in_time: assert property (
    shuts |->
    since_end <= time_of(end_rounds) + quiet + end_over);

  assert_adapter_mainband_inv_counts_since_flit_end_ordered: assert property (
      end_rounds <= rounds && end_over <= over &&
      end_over <= since_end && since_end <= since_move
  );

  // State after the end of a flit
  assert_adapter_mainband_inv_open_flag_matches_position: assert property (
    is_open == in_flit);

  assert_adapter_mainband_inv_open_flag_clears_in_time: assert property (
      (since_end < 13'd2 || !is_open_new) &&
      (since_end < 13'd3 || !is_open_old && !is_open_1) &&
      (since_end < 13'd4 || !is_open_2) && (since_end < 13'd5 || !is_open_3)
  );

  // Each stage holds the value from one or two clocks before the last one
  logic [4:0] open_was;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) open_was <= '0;
    else open_was <= {open_was[3:0], in_flit};
  end

  assert_adapter_mainband_inv_open_history_matches_model: assert property (
    seen_was_open == open_was[3:0]);

  assert_adapter_mainband_inv_lost_flag_matches_model: assert property (
      (cleared || seen_lost == fails) && (!seen_closed || !seen_lost)
  );

  assert_adapter_mainband_inv_open_flag_stages_old_or_new: assert property (
      is_open_new == open_was[0] && is_open_old == open_was[1] &&
      is_open_1 inside {open_was[0], open_was[1]} &&
      is_open_2 inside {open_was[1], open_was[2]} &&
      is_open_3 inside {open_was[2], open_was[3]}
  );

  // Within a flit the clock of a compliant remote runs, and each part of the
  // round trip takes one edge or one clock. Between two flits the control clock
  // may miss the end of the first flit, but only for a few clocks.
  localparam int EDGE_MAX = WORD_CLOCKS + 2;
  localparam int WAY_MAX = 5 * EDGE_MAX + 2;
  wire [9:0] way_edges = flip_3 == sign_3 ? 10'(4 * EDGE_MAX) :
    flip_2 == sign_3 ? 10'(3 * EDGE_MAX) :
    flip_old == sign_3 ? 10'(2 * EDGE_MAX) :
    flip_new == sign_3 ? 10'(EDGE_MAX) : 10'd0;
  wire [9:0] way_max = change ? 10'(WAY_MAX + 6) : flipped ?
    10'(WAY_MAX) + (sign_2 == flip ? 10'd4 : sign_old == flip ? 10'd3 :
      sign_new == flip ? 10'd2 : 10'd1) :
    way_edges + (rx_moves ? 10'd2 : rx_idle + 10'd3);

  assert_adapter_mainband_inv_flip_at_stages_when_idle: assert property (
    !rx_moves |->
    (rx_idle < 10'd1 || sign_new == flip) &&
    (rx_idle < 10'd2 || sign_old == flip && sign_1 == flip) &&
    (rx_idle < 10'd3 || sign_2 == flip) &&
    (rx_idle < 10'd4 || sign_3 == flip) && (rx_idle < 10'd5 || !change));

  assert_adapter_mainband_inv_quiet_count_follows_idle_time: assert property (
      (quiet == 10'(QUIET) || quiet + 10'd5 >= rx_idle) &&
      (!in_flit || rx_moves || open_quiet == 10'(QUIET) ||
       open_quiet + 10'd5 >= rx_idle) &&
      open_quiet <= quiet &&
      (over == '1 || 10'(over) + 10'(QUIET + 6) >= rx_idle)
  );

  // The rest of an open flit is reported once, soon after that
  wire [9:0] loss_for = word_for > error_for ? word_for : error_for;
  wire [12:0] shut_for = 13'(over) < 13'(loss_for) ?
    13'(over) : 13'(loss_for);

  assert_adapter_mainband_inv_loss_time_within_idle_time: assert property (
      loss_for <= rx_idle &&
      (loss_for == '0 || rx_moves || want || in_flit && !cleared) &&
      (active ? shut_for <= 13'd3 : shut_for <= 13'd4 ||
       moved_for >= shut_for - 13'd4)
  );

  // Signal that RDI has left Active is set only with the gate shut
  assert_adapter_mainband_inv_rdi_down_only_after_shut: assert property (
    gone == seen_gone &&
    (!gone || cleared || seen_left && off) &&
    (seen_left && off && !cleared ||
      !gone_new && !gone_old && !gone_1 && !gone_2 && !gone_3));

  // Timer runs from the point where the gate is known to be shut
  wire [24:0] late_for = word_late > error_late ? word_late : error_late;

  assert_adapter_mainband_inv_shut_rounds_in_time: assert property (
    shuts && !off |->
    rounds <= 3'd2 && moved_for <= time_of(rounds) + quiet + over);

  assert_adapter_mainband_inv_shut_wait_bounded: assert property (
    shuts && waited < 3'd4 |->
    moved_for <= 13'(3 * ROUND + 2) + 13'(waited));

  assert_adapter_mainband_inv_unknown_time_bounded: assert property (
    goes_on || unknown_for == '0 ||
    !want && (active ? unknown_for <= moved_for &&
      moved_for <= 13'(3 * ROUND + 1) :
      unknown_for <= 13'(3 * ROUND + 2) + moved_for));

  assert_adapter_mainband_inv_late_word_time_while_active: assert property (
    active |->
    late_for <= 25'(moved_for) &&
    (want || late_for == '0 || moved_for <= 13'(3 * ROUND + 1)));

  assert_adapter_mainband_inv_late_word_time_after_shut: assert property (
    !active && !goes_on |->
    late_for <= 25'(3 * ROUND + 2) + 25'(moved_for));

  assert_adapter_mainband_inv_flit_timer_only_after_shut: assert property (
      (goes_on || goes_for == '0 || !in_flit) &&
      (goes_for == '0 || cleared || !active && !want && off) &&
      (!(word_q && word_due) || word_told) &&
      (!(error_q && error_due) || error_told)
  );
  wire too_long = goes_on && timeout != '0 && goes_for >= timeout;

  // Flit that has ended remains visible for some clocks
  wire [2:0] ended_for = in_flit ? 3'd0 : open_was[0] ? 3'd1 :
    open_was[1] ? 3'd2 : open_was[2] ? 3'd3 : open_was[3] ? 3'd4 : 3'd5;
  for (genvar i = 0; i < 5; i++) begin : g_waited_lately
    assert_adapter_mainband_inv_wait_history_matches_open: assert property (
        !active && !cleared && int'(waited) >= i |->
        waited_lately[i] == open_was[i]
    );
  end

  assert_adapter_mainband_inv_loss_reported_once: assert property (
      (!(word_rests || error_rests) || waits || too_long ||
        timeout != timeout_q) &&
      (!word_rests || word_q) && (!error_rests || error_q) &&
      (!(word_rests || error_rests) || !change && sign_new == sign_3 &&
        sign_old == sign_3 && sign_1 == sign_3 && sign_2 == sign_3 &&
        (rx_moves || flip == sign_3))
  );

  assert_adapter_mainband_sep_inv_edges_match_model: assert property (
    edges_now <= edges_model &&
    rx_moves == (edges_now != 0));

  assert_adapter_mainband_inv_open_history_clear_in_reset: assert property (
      rx_rst |-> open_was == '0 && open_quiet == 0
  );

  // Flit ends on an edge, so the last edge is recent while the flit is still
  // visible
  assert_adapter_mainband_inv_quiet_count_only_in_flit: assert property (
      open_quiet == 0 || open_was[3] || open_was[4]
  );

  assert_adapter_mainband_inv_idle_time_in_flit_bounded: assert property (
    keeps_whole |->
    (rx_moves || (in_flit ? rx_idle < 10'(EDGE_MAX) : !open_was[0] &&
      (open_was[4:1] == '0 || rx_idle <= (open_was[1] ? 10'd0 :
        open_was[2] ? 10'd1 : open_was[3] ? 10'd2 : 10'd3)))));

  // With the clock stopped a shut gate then clears within a few clocks
  assert_adapter_mainband_inv_idle_time_after_flit_end_max_7: assert property (
    shuts |-> end_over <= 4'd7);

  // No flit starts later than two rounds after the end of a flit
  assert_adapter_mainband_inv_no_flit_two_rounds_after_shut: assert property (
      shuts && rounds_now >= 3'd2 |-> !in_flit
  );

  // Only a flit of several beats can be open between two beats
  if (BEATS > 1) begin : g_several_beats
    // No flit starts with the gate shut, so an open flit has been detected by
    // then
    assert_adapter_mainband_inv_open_flit_seen_after_shut: assert property (
      off && !cleared && in_flit |->
      (waited < 3'd1 || open_was[0]) && (waited < 3'd2 || open_was[1]) &&
      (waited < 3'd3 || open_was[2]) && (waited < 3'd4 || open_was[3]));

    assert_adapter_mainband_inv_quiet_count_in_flit_bounded: assert property (
        keeps_whole && is_open_3 |-> open_quiet <= way_max
    );

    // Without an edge each part of the way back settles within a clock, and
    // then the time without edges counts
    assert_adapter_mainband_inv_open_flit_at_stages_when_idle: assert property (
      !rx_moves && in_flit |->
      (rx_idle < 10'd1 || open_was[0]) && (rx_idle < 10'd2 || open_was[1]) &&
      (rx_idle < 10'd3 || open_was[2]) && (rx_idle < 10'd4 || open_was[3]));

    assert_adapter_mainband_inv_loss_pending_only_when_shut: assert property (
      word_q || error_q |->
      !active && !open);

    assert_adapter_mainband_inv_late_word_time_with_timer: assert property (
      goes_on |->
      late_for <= 25'(6 * ROUND + 12) + 25'(goes_for) || goes_for == '1);

    assert_adapter_mainband_inv_late_word_reported_by_timeout: assert property (
      late_for != '0 |->
      open_was[0] && (!goes_on || timeout_q == '0 ||
        timeout != timeout_q || goes_for <= timeout_q));

    assert_adapter_mainband_inv_open_history_after_shut: assert property (
      off && !cleared && open_was[0] |->
      (waited < 3'd2 || open_was[1]) && (waited < 3'd3 || open_was[2]) &&
      (waited < 3'd4 || open_was[3]));

    assert_adapter_mainband_inv_timer_within_flit_rest_time: assert property (
        in_flit |-> 25'(goes_for) <= rest_for
    );

    assert_adapter_mainband_inv_flit_rest_before_timeout: assert property (
        keeps_whole && timeout != '0 && goes_for != '0 |->
        25'(goes_for) + 25'd8 < 25'(timeout) + 25'(ended_for)
    );

    assert_adapter_mainband_inv_position_only_with_flit_format: assert property (
      in_flit && !cleared |-> is_flit);

    assert_adapter_mainband_inv_position_only_while_busy: assert property (
      in_flit && !cleared |-> busy);

    // Each edge without a word brings the end closer
    assert_adapter_mainband_inv_rdi_down_at_stages_in_time: assert property (
      in_flit && !cleared |->
      (seen_silent < 6'd1 || gone_new) &&
      (seen_silent < 6'd2 || gone_old && gone_1) &&
      (seen_silent < 6'd3 || gone_2) && (seen_silent < 6'd4 || gone_3));

    assert_adapter_mainband_inv_filler_starts_in_time: assert property (
      in_flit && !cleared |->
      seen_silent <= 6'd4 ||
      failed && 6'(place) + 6'd3 >= seen_silent);

    assert_adapter_mainband_inv_no_silence_count_when_open: assert property (
        open || seen_closed |-> seen_silent == '0
    );
  end

  assert_adapter_mainband_inv_edge_count_starts_at_shut: assert property (
      (!cancel || tail_edges <= 5'd1) && (!in_flit || tail_edges == 0)
  );

  assert_adapter_mainband_inv_second_round_implies_edges: assert property (
      shuts && !in_flit && rounds_now == 3'd2 |->
      tail_edges >= 5'(round_edges)
  );

  assert_adapter_mainband_inv_third_round_after_four_edges: assert property (
      shuts && !in_flit && rounds_now >= 3'd3 |-> tail_edges >= 5'd4
  );

  // After the second to last round no flit is in progress. The wait for this to
  // become visible is over when the last round ends.
  localparam bit [2:0] LAST = 3'(ROUNDS - 1);

  assert_adapter_mainband_inv_wait_count_matches_rounds: assert property (
    shuts |->
    (rounds != 3'd2 || (sign_2 == sign_3 || waited >= 3'd1) &&
      (!change || waited >= 3'd2)) &&
    (rounds != 3'd3 || waited >= 3'd3 &&
      (sign_2 == sign_3 && !change || waited == 3'd4)) &&
    (rounds < 3'd4 || waited == 3'd4));

  assert_adapter_mainband_inv_busy_low_in_last_round: assert property (
    shuts && !in_flit |->
    (end_rounds != LAST || change || !flipped || !busy &&
      (sign_new == sign_3 || !busy_new) && (sign_old == sign_3 || !busy_old) &&
      (sign_2 == sign_3 || !busy_1)) &&
    (end_rounds <= LAST && !(end_rounds == LAST && change) ||
      !busy && !busy_new && !busy_1 && !busy_old && !busy_2) &&
    (end_rounds <= LAST || !busy_3));

  assert_adapter_mainband_inv_round_count_bounded: assert property (
      shuts && !in_flit |-> end_rounds <= 3'(ROUNDS)
  );

  assert_adapter_mainband_inv_close_request_time_bounded: assert property (
    !want && active |->
    wait_age <= moved_for && wait_age <= 13'(2 * ROUND + 4));

  assert_adapter_mainband_inv_wait_matches_checker: assert property (
    seen_wait == wait_age);

  assert_adapter_mainband_inv_position_matches_checker: assert property (
    !cleared |-> seen_place == place);

  assert_adapter_mainband_inv_position_matches_model: assert property (
    (!cleared |-> seen_now == place) and
    (seen_closed |-> seen_now == '0));

  assert_adapter_mainband_inv_checker_shut_state_matches_gate: assert property (
    (cleared || !seen_closed) &&
    (!(cleared && want) || seen_closed && seen_place == 0));

  assert_adapter_mainband_inv_shut_time_bounded: assert property (
      !want && !active && !cleared |->
      wait_age <= 13'(2 * ROUND + 5) + (moved ? '0 : since_end)
  );

endmodule

// Format and the Retry setting in use are stable while any gate is open,
// and a flit in progress keeps the echo of the transmit gate high
module format_in_use_inv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
#(
  localparam int BEATS = FLIT_BYTES / N_BYTES,

  // Levels of the formats, plus the one for Retry
  parameter int LEVELS = 5
) (
  input logic rst,
  input logic tx_rst,
  input logic gates_wanted,
  input format_t used,
  input logic retry_used,
  input logic rx_shut,
  input logic [LEVELS-1:0] in_use,
  input logic [LEVELS-1:0] tx_cmd,
  input logic [LEVELS-1:0] tx_settled,
  input logic [LEVELS-1:0] at_tx,
  input logic gate_cmd,
  input logic gate_settled,
  input logic sink_cmd,
  input logic sink_settled,
  input logic busy,
  input logic committed,
  input logic payload,
  input int seen_place,
  input int seen_own,

  // Wait counters for each level, and the counters of the checker
  input logic [5:0] gate_edges,
  input logic [5:0] gate_waits,
  input logic [5:0] sink_waits,
  input logic sink_arrived,
  input logic tx_gate,
  input logic tx_sink,
  input logic sink_acts,

  // Value sampled at the last edge of `clk`
  input logic sink_seen,

  // Sink waits for a gate that is opening, and the time since that started
  input logic sink_held,
  input logic [5:0] gate_opens,
  input logic [LEVELS-1:0] format_wanted,
  input logic [LEVELS-1:0] follow_arrived,
  input logic [LEVELS-1:0][5:0] follow_waits,
  input logic ready_due,
  input logic [5:0] tx_wait,
  input logic [5:0] sink_wait,
  input logic [5:0] ready_wait
);

  int place;
  if (BEATS > 1) assign place = int'(D2DMainbandModule.flitTx.place);
  else assign place = 0;

  default disable iff (rst);

  wire all_shut = !gates_wanted && rx_shut && !gate_cmd && gate_settled &&
    !sink_cmd && sink_settled;
  wire [3:0] used_256b = {used[END_HEADER], used[START_HEADER],
    used[LAT_OPT], used[LAT_OPT_OPTIONAL]};
  wire [LEVELS-1:0] used_levels = LEVELS == 6 ?
    LEVELS'({retry_used, used[FLIT_68B], used_256b}) :
    LEVELS'({retry_used, used_256b});

  assert_adapter_mainband_inv_format_command_matches_use: assert property (
    !all_shut |->
    used_levels == in_use && tx_cmd == in_use && tx_settled == '1);

  assert_adapter_mainband_inv_format_reached_tx: assert property (
    !all_shut && !tx_rst |->
    at_tx == in_use);

  assert_adapter_mainband_inv_one_gate_open: assert property (
    !(tx_gate && tx_sink));

  assert_adapter_mainband_inv_started_flit_is_busy: assert property (
    committed |-> busy);
  if (BEATS > 1) begin : g_several_beats
    assert_adapter_mainband_inv_position_only_in_started_flit: assert property (
      place != 0 |-> committed);
  end

  // Beats from FDI and those of the Adapter have separate counts
  assert_adapter_mainband_inv_position_matches_checker: assert property (
    disable iff (rst)
    seen_place == (committed && payload ? place : 0));

  assert_adapter_mainband_inv_local_flit_position_matches: assert property (
    disable iff (rst)
    seen_own == (committed && !payload ? place : 0) ||
    !committed && sink_acts && at_tx[LEVELS-1] && at_tx[LEVELS-2:0] != 0);

  assert_adapter_mainband_inv_adapter_flit_only_with_retry: assert property (
    disable iff (rst)
    committed && !payload |-> at_tx[LEVELS-1]);

  // Time bounds. With the gate shut each edge sends a beat of the flit.
  wire [5:0] beats_left = committed ? 6'(BEATS - place) : 6'd0;
  if (BEATS > 1) begin : g_flit_ends
    assert_adapter_mainband_inv_flit_ends_after_gate_shut: assert property (
      disable iff (rst)
      !gate_cmd && gate_edges >= 6'd4 && committed |->
        gate_edges + beats_left <= 6'(BEATS + 4));
  end else begin : g_beat_ends
    // Single beat has been sent by then
    assert_adapter_mainband_inv_no_flit_after_gate_settles: assert property (
      disable iff (rst)
      !gate_cmd && gate_edges >= 6'd4 |-> !committed);
  end

  assert_adapter_mainband_inv_gate_settles_in_time: assert property (
    disable iff (rst)
    tx_gate || tx_wait <= 6'(gate_waits));

  assert_adapter_mainband_inv_no_sink_wait_once_seen: assert property (
    disable iff (rst)
    sink_seen |-> sink_wait == 0);

  assert_adapter_mainband_inv_sink_acts_in_time: assert property (
    disable iff (rst)
    !tx_sink || sink_acts || sink_wait <= (sink_held ? 6'(gate_opens) :
      6'd11 + 6'(sink_waits)));

  // First the sink has to shut, then the format is taken, and then each of its
  // levels crosses to `tx_clk`
  assert_adapter_mainband_inv_sink_ends_in_time_for_ready: assert property (
    disable iff (rst)
    ready_due && !sink_arrived |-> ready_wait <= 6'(sink_waits) + 6'd1);

  assert_adapter_mainband_inv_format_changes_in_time_for_ready: assert property (
    disable iff (rst)
    ready_due && sink_arrived && format_wanted != in_use |->
      ready_wait <= 6'd22);
  for (genvar i = 0; i < LEVELS; i++) begin : g_level
    assert_adapter_mainband_inv_format_settles_in_time_for_ready: assert property (
      disable iff (rst)
      ready_due && sink_arrived && format_wanted == in_use &&
      !follow_arrived[i] |-> ready_wait <= 6'd24 + 6'(follow_waits[i]));
  end

endmodule

// Mainband takes a new parity setting like a new format. First the sink has
// to shut, then the setting is taken, and then it crosses to `tx_clk`.
module parity_follows_inv (
  input logic rst,
  input logic due,
  input logic [5:0] follow_wait,
  input logic [4:0] wanted,
  input logic [4:0] in_use,
  input logic has_changed,
  input logic sink_arrived,
  input logic [5:0] sink_waits,
  input logic on_arrived,
  input logic [5:0] on_waits
);

  assert_adapter_mainband_inv_sink_shut_wait_bounded: assert property (
    disable iff (rst)
    due && !sink_arrived |-> follow_wait <= sink_waits + 6'd1);

  assert_adapter_mainband_inv_setting_taken_within_22_cycles: assert property (
    disable iff (rst)
    due && sink_arrived && (wanted != in_use || has_changed) |->
    follow_wait <= 6'd22);

  assert_adapter_mainband_inv_tx_enable_wait_bounded: assert property (
    disable iff (rst)
    due && sink_arrived && wanted == in_use && !on_arrived |->
    follow_wait <= 6'd24 + on_waits);

  assert_adapter_mainband_inv_new_setting_within_45_cycles: assert property (
    follow_wait <= 6'd45);

endmodule

// Transmit gate opens only after the settings and the epoch of Retry have
// settled, so the engine never works with partly updated values
module retry_gate_inv #(
  // Includes the bits of the fill count for the 68B format
  parameter int SETTINGS = 20
) (
  input logic rst,
  input logic tx_clk,
  input logic tx_rst,
  input logic tx_gate,
  input logic [7:0] wanted_flitTime,

  // Each crossing, from the source of the level to the last flop
  input logic gate_cmd,
  input logic gate_settled,
  input logic [5:0] gate_way,
  input logic hold_cmd,
  input logic hold_settled,
  input logic [5:0] hold_way,
  input logic epoch,
  input logic epoch_cmd,
  input logic epoch_settled,

  // Sequence numbers of the receive side
  input logic rx_number_rst,
  input logic [7:0] rx_good,
  input logic [7:0] rx_count,

  // Retry settings with their synchronizer stages
  input logic [SETTINGS-1:0] settings,
  input logic [SETTINGS-1:0] stage_1,
  input logic [SETTINGS-1:0] stage_2,
  input logic [SETTINGS-1:0] stage_3
);

  // Values that the first flops may hold, from one or two edges ago
  logic [SETTINGS-1:0] stage_new, stage_old;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) {stage_new, stage_old} <= '0;
    else {stage_new, stage_old} <= {settings, stage_new};
  end

  default disable iff (rst);

  wire gate_moves = gate_cmd || !gate_settled;
  wire frozen = hold_cmd || !hold_settled || gate_moves;

  assert_adapter_mainband_inv_epoch_settled_when_gate_moves: assert property (
    gate_moves |->
    epoch_settled && epoch_cmd == epoch);

  // Crossing is {cmd, new, first, old, second, third}
  wire past_new = !hold_cmd || gate_moves || hold_way[4];
  wire past_old = !hold_cmd || gate_moves || hold_way[2];
  wire past_third = !hold_cmd || gate_moves || hold_way[0];

  assert_adapter_mainband_inv_frozen_settings_at_all_stages: assert property (
    frozen |->
    (!past_new || stage_new == settings) &&
    (!past_old || stage_old == settings && stage_1 == settings) &&
    (!past_third || stage_2 == settings));

  assert_adapter_mainband_inv_settings_settled_when_gate_moves: assert property (
    gate_moves |->
    stage_2 == settings &&
    (stage_3 == settings || gate_cmd && gate_way[4:0] == '0));

  assert_adapter_mainband_inv_flit_time_not_zero: assert property (
      (!frozen || settings[19:12] != 0) && (!tx_gate || wanted_flitTime != 0)
  );

  // Receive side never holds a sequence number of 0
  assert_adapter_mainband_inv_record_numbers_not_zero: assert property (
    disable iff (rx_number_rst)
    rx_good != 0 && rx_count != 0);

endmodule

// Parity setting in use is the agreed one on both sides, from before a gate
// opens until both are shut
module parity_in_use_inv (
  input logic rst,
  input logic tx_rst,
  input logic tx_gate,
  input logic rx_wanted,
  input logic rx_shut,
  input logic gate_cmd,
  input logic gate_settled,
  input logic [4:0] agreed,
  input logic [4:0] in_use,

  // Enable for transmit parity, crossing to the transmit clock
  input logic on_cmd,
  input logic on_settled,
  input logic on_tx,

  // Parity is due, for sending or for receiving
  input logic tx_due,
  input logic tx_sink,
  input logic rx_due
);

  default disable iff (rst);

  wire flits_go = tx_gate || rx_wanted || !rx_shut || gate_cmd ||
    !gate_settled;

  assert_adapter_mainband_inv_agreed_parity_in_use_when_open: assert property (
    flits_go |-> in_use == agreed);

  assert_adapter_mainband_inv_parity_enable_settled_when_open: assert property (
    flits_go |->
    on_cmd == in_use[4] && on_settled && (tx_rst || on_tx == in_use[4]));

  assert_adapter_mainband_inv_tx_parity_only_while_open: assert property (
    disable iff (rst || tx_rst)
    tx_due |-> on_tx && (flits_go || tx_sink));

  assert_adapter_mainband_inv_rx_parity_only_when_agreed: assert property (
    rx_due |-> in_use[3] && !rx_shut);

endmodule

// Number of bytes between parity beats changes only while parity is off on
// both sides, so the transmit side never samples a change
module parity_inserts_inv
  import verif_cfg_pkg::*;
(
  input logic rst,
  input logic tx_rst,
  input logic flits_go,
  input logic [4:0] wanted,
  input logic [4:0] in_use,
  input logic off_followed,
  input logic on_cmd,
  input logic on_settled,
  input logic on_tx,
  input logic was_on,
  input logic [2:0] first_inserts,
  input logic path_irdy,
  input logic tx_sink
);

  function automatic bit fits(input logic [2:0] code);
    return code < 3 && (64 << code) >= N_BYTES;
  endfunction

  default disable iff (rst);

  assert_adapter_mainband_inv_insert_count_fits_beat: assert property (
      (wanted[4:3] == '0 || fits(wanted[2:0])) &&
      (in_use[4:3] == '0 || fits(in_use[2:0])) &&
      (!(wanted[4] && in_use[4]) || wanted[2:0] == in_use[2:0])
  );

  assert_adapter_mainband_inv_disable_waits_for_tx: assert property (
      (!off_followed || !in_use[4] && in_use[2:0] == wanted[2:0]) &&
      (!(off_followed || wanted[4] && !in_use[4]) ||
        !on_cmd && on_settled && !on_tx)
  );

  assert_adapter_mainband_inv_insert_count_in_use_on_tx: assert property (
      in_use[4] && was_on && on_tx |-> first_inserts == in_use[2:0]
  );

  assert_adapter_mainband_inv_offer_sent_without_sink: assert property (
    disable iff (rst || tx_rst)
    path_irdy && !tx_sink |-> flits_go);

endmodule

bind D2DMainbandModule parity_inserts_inv u_inserts_inv (
  .rst(reset), .tx_rst(io_clkRst_txDivRst), .flits_go(u_parity_inv.flits_go),
  .wanted(AdapterMainbandView.u_parity.wanted), .in_use(parityInUse),
  .off_followed(AdapterMainbandView.u_parity.off_followed),
  .on_cmd(parityOnTx.cmd), .on_settled(parityOnTx.io_settled),
  .on_tx(parityOnTx.io_out), .was_on(AdapterMainbandView.u_parity.was_on),
  .first_inserts(AdapterMainbandView.u_parity.first_inserts),
  .path_irdy(AdapterMainbandView.u_parity.path_irdy),
  .tx_sink(parityTx.io_sink));

// Error of a Lane as it crosses to the registers. It lasts for 64 edges,
// and at most eight edges fall into one control clock, so only one change is in
// flight at a time.
module parity_errors_inv (
  input logic clk,
  input logic rst,
  input logic [63:0] errors,
  input logic [63:0] there,
  input logic [63:0] told_before,

  // Any Lane, selected by the checker
  input logic [5:0] lane,
  input logic error,
  input logic [6:0] level_edges,
  input logic [3:0] edges,
  input logic [1:0] risen,
  input logic [1:0] told,
  input logic [2:0] untold
);

  // Values sampled by the last clocks, the newest first
  logic [63:0] was[5];
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was <= '{default: '0};
    else was <= '{errors, was[0], was[1], was[2], was[3]};
  end
  wire [5:0] way = {error, was[0][lane], was[1][lane], was[2][lane],
    was[3][lane], was[4][lane]};
  wire [4:0] changes = way[5:1] ^ way[4:0];

  default disable iff (rst);

  assert_adapter_mainband_inv_max_8_rx_edges_per_cycle: assert property (
    edges <= 4'd8);

  assert_adapter_mainband_inv_one_error_change_in_synchronizer: assert property (
    $countones(changes) <= 1);
  for (genvar i = 0; i < 5; i++) begin : g_change
    assert_adapter_mainband_inv_error_level_age_bounded: assert property (
        changes[4 - i] |-> level_edges <= 7'(edges) + 7'(8 * i)
    );
  end

  assert_adapter_mainband_inv_error_synchronizer_old_or_new: assert property (
      (there[lane] == was[2][lane] || there[lane] == was[3][lane]) &&
      (told_before[lane] == was[3][lane] || told_before[lane] == was[4][lane])
  );

  // Value between two equal stages is equal too, and otherwise it is one
  // side of the only change
  assert_adapter_mainband_inv_reported_errors_match_level: assert property (
      2'(risen - told) == 2'(error && !told_before[lane]) &&
      (told_before[lane] == there[lane] || error == there[lane])
  );

  assert_adapter_mainband_inv_unreported_error_time_bounded: assert property (
    risen == told && untold == '0 ||
    risen != told &&
    untold <= 3'(was[0][lane]) + 3'(was[1][lane]) + 3'(was[2][lane]) +
      3'(was[3][lane]));

endmodule

bind D2DMainbandModule parity_errors_inv u_errors_inv (
  .clk(clock), .rst(reset), .errors(parityRx.io_errors), .there(errorBytes),
  .told_before(io_state_flit_parity_errors_REG),
  .lane(AdapterMainbandView.u_parity.lane),
  .error(AdapterMainbandView.u_parity.rx_error),
  .level_edges(AdapterMainbandView.u_parity.level_edges),
  .edges(4'(AdapterMainbandView.u_clocks.rx_edges -
            AdapterMainbandView.u_clocks.rx_seen)),
  .risen(AdapterMainbandView.u_parity.errors),
  .told(AdapterMainbandView.u_parity.told),
  .untold(AdapterMainbandView.u_parity.untold));
