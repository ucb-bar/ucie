// Facts about the queue internals, proven first, that make the rules of
// ucie_rx_queue_fv fully provable. Each holds at any moment, so they have no
// clock, as a restart needs no clock edge. They state that every copy of a
// count lies between the source and the destination of its transfer.

module ucie_rx_queue_facts
  import verif_cfg_pkg::*;
#(
  localparam int PtrBits = $clog2(DEPTH) + 1
) (
  input logic clk,
  input logic rx_clk,
  input logic chip_clk,
  input logic chip_rst,
  input logic rx_rst,
  input logic drop,
  input logic clear,

  input logic starts_over,
  input logic is_unused,
  input logic was_torn,
  input logic word_taken,
  input logic torn,
  input logic has_stopped,
  input logic [2:0] stop_age,
  input logic two_turns_done,
  input logic [3:0] chip_edges,
  input logic [3:0] rx_edges,
  input logic [PtrBits:0] received,
  input logic [PtrBits:0] passed_on,
  input logic [PtrBits:0] put_in,
  input logic [PtrBits:0] taken_out,
  input logic [PtrBits:0] taken_out_seen[5],

  input logic is_watching,
  input logic is_past,
  input logic watch_starts,
  input logic [PtrBits:0] watched_count,
  input logic [WORD_BITS-1:0] watched_word,
  input logic [DEPTH-1:0][WORD_BITS-1:0] stored,
  input logic [WORD_BITS-1:0] word_out,
  input logic word_leaves,
  input logic [3:0] wait_age,

  input logic write_reset,
  input logic read_reset,
  input logic [PtrBits-1:0] count,
  input logic [PtrBits-1:0] write_gray,
  input logic [PtrBits-1:0] read_count,
  input logic [PtrBits-1:0] read_gray,

  // The three flops of each synchronizer, the first one first
  input logic [2:0][PtrBits-1:0] write_copy,
  input logic [2:0][PtrBits-1:0] read_copy,
  input logic [2:0] drop_copy,
  input logic [2:0] clear_copy,
  input logic valid_flop,

  // Read side's view of whether the write side is up, through two
  // synchronizers in series. A restart clears the first one immediately.
  input logic [2:0] writer_copy,
  input logic [2:0] writer_first_copy,
  input logic writer_says_up,
  input logic writer_first_rst,
  input logic enq_ready,
  input logic reader_is_up,
  input logic writer_is_up
);

  // First flop of each path shows the value of the last edge or, if
  // captured late, the value before it. Bit 0 belongs to the last edge.
  logic [1:0] drop_captured, clear_captured, writer_captured, first_captured;
  always_ff @(posedge chip_clk or posedge chip_rst) begin
    if (chip_rst) begin
      drop_captured <= '1;
      clear_captured <= '0;
    end else begin
      drop_captured <= {drop_captured[0], drop};
      clear_captured <= {clear_captured[0], clear};
    end
  end
  always_ff @(posedge chip_clk or posedge read_reset) begin
    if (read_reset) writer_captured <= '0;
    else writer_captured <= {writer_captured[0], writer_first_copy[2]};
  end
  always_ff @(posedge chip_clk or posedge writer_first_rst) begin
    if (writer_first_rst) first_captured <= '0;
    else first_captured <= {first_captured[0], writer_says_up};
  end

  function automatic logic [PtrBits-1:0] to_bin(input logic [PtrBits-1:0] g);
    for (int i = 0; i < PtrBits; i++) to_bin[i] = ^(g >> i);
  endfunction

  typedef logic [PtrBits-1:0] count_t;

  ///////////////////
  // Late captures //
  ///////////////////

  // Gray count changes one bit at a time, so a late bit shows the count
  // before the last change, never an earlier one. This requires wires whose
  // delays differ by less than one period of the source clock.
  count_t write_before, write_seen, write_seen_before, write_before_seen;
  always_ff @(posedge rx_clk or posedge write_reset) begin
    if (write_reset) write_before <= '0;
    else if (word_taken) write_before <= write_gray;
  end
  always_ff @(posedge chip_clk or posedge read_reset) begin
    if (read_reset) begin
      write_seen <= '0;
      write_seen_before <= '0;
      write_before_seen <= '0;
    end else begin
      write_seen <= write_gray;
      write_seen_before <= write_seen;
      write_before_seen <= write_before;
    end
  end

  count_t read_before, read_seen, read_seen_before, read_before_seen;
  always_ff @(posedge chip_clk or posedge read_reset) begin
    if (read_reset) read_before <= '0;
    else if (is_unused) read_before <= '0;
    else if (word_leaves) read_before <= read_gray;
  end
  always_ff @(posedge rx_clk or posedge write_reset) begin
    if (write_reset) begin
      read_seen <= '0;
      read_seen_before <= '0;
      read_before_seen <= '0;
    end else begin
      read_seen <= read_gray;
      read_seen_before <= read_seen;
      read_before_seen <= read_before;
    end
  end

  // Restart and a torn edge change several bits, and then any mix may be
  // captured. Both counts are stable from the fourth edge after a restart until
  // the first word.
  logic write_moved_freely, read_moved_freely;
  always_ff @(posedge chip_clk or posedge read_reset) begin
    if (read_reset) write_moved_freely <= 1'b1;
    else write_moved_freely <= was_torn || chip_edges < 4'd4;
  end
  always_ff @(posedge rx_clk or posedge write_reset) begin
    if (write_reset) read_moved_freely <= 1'b1;
    else read_moved_freely <= rx_edges < 4'd4;
  end
  for (genvar i = 0; i < PtrBits; i++) begin : g_bit
    always_comb assume_write_bit_late_once: assume (
      !write_moved_freely ->
      write_copy[0][i] == write_seen[i] ||
      write_seen != write_seen_before &&
        write_copy[0][i] == write_before_seen[i]);
    always_comb assume_read_bit_late_once: assume (
      !read_moved_freely ->
      read_copy[0][i] == read_seen[i] ||
      read_seen != read_seen_before &&
        read_copy[0][i] == read_before_seen[i]);
  end

  /////////////////////
  // After a restart //
  /////////////////////

  wire is_in_use = two_turns_done && !was_torn;
  always_comb fact_unused: assert (
      is_unused && !write_reset ->
    count == '0 && write_gray == '0 && write_before == '0 && put_in == '0 &&
    taken_out == '0);
  for (genvar i = 0; i < 3; i++) begin : g_clean
    always_comb fact_write_copy_clean: assert (
      is_unused && !read_reset && !write_reset && chip_edges > 4'(i + 2) ->
        write_copy[i] == '0);
    always_comb fact_read_copy_clean: assert (
      is_unused && !read_reset && !write_reset && rx_edges > 4'(i + 2) ->
        read_copy[i] == '0);
  end
  always_comb fact_write_bin_clean: assert (
      is_unused && !read_reset && !write_reset ->
      (chip_edges < 4'd3 || write_seen_bin == '0) &&
      (chip_edges < 4'd4 || write_seen_before_bin == '0 &&
                            write_before_seen_bin == '0) &&
      (chip_edges < 4'd5 || write_copy_bin[1] == '0) &&
      (chip_edges < 4'd6 || write_copy_bin[2] == '0));
  always_comb fact_read_side_clean: assert (
      is_unused && !read_reset && !write_reset && chip_edges == 4'd8 ->
      read_count == '0 && read_gray == '0 && read_before == '0 &&
      !valid_flop && write_seen == '0 && write_seen_before == '0 &&
      write_before_seen == '0);
  always_comb fact_read_seen_clean: assert (
      is_unused && !read_reset && !write_reset && rx_edges == 4'd8 ->
      read_seen == '0 && read_seen_before == '0 && read_before_seen == '0);
  always_comb fact_no_reset_in_use: assert (
      !is_unused -> two_turns_done && !write_reset && !starts_over);
  always_comb fact_no_reset_after_turns: assert (
      two_turns_done -> !write_reset && !read_reset);
  always_comb fact_sides_stay_up: assert (
      !is_unused -> reader_is_up && writer_is_up);

  ////////////
  // Counts //
  ////////////

  function automatic logic is_one_before(input count_t earlier,
                                         input count_t later);
    return to_bin(earlier) + count_t'(1) == to_bin(later) ||
           earlier == '0 && later == '0;
  endfunction

  always_comb fact_write_count: assert (
      !write_reset && !was_torn ->
    count == put_in[PtrBits-1:0] && to_bin(write_gray) == count);
  always_comb fact_write_before: assert (
      is_in_use && !write_reset ->
    is_one_before(write_before, write_gray));
  always_comb fact_write_before_seen: assert (
      two_turns_done && (!was_torn || stop_age == '0) ->
      is_one_before(write_before_seen, write_seen));
  always_comb fact_read_count: assert (
      !read_reset && two_turns_done ->
    to_bin(read_gray) == read_count &&
    read_count == taken_out[PtrBits-1:0]);
  always_comb fact_read_before: assert (
      !read_reset && two_turns_done ->
    is_one_before(read_before, read_gray));
  always_comb fact_read_before_seen: assert (
      !read_reset && !write_reset && two_turns_done ->
      is_one_before(read_before_seen, read_seen));

  // Words since the restart, excluding one that arrived on a torn edge
  logic [PtrBits:0] whole;
  always_ff @(posedge rx_clk or posedge starts_over) begin
    if (starts_over) whole <= '0;
    else if (word_taken && !torn) whole <= whole + (PtrBits + 1)'(1);
  end
  always_comb fact_whole: assert (
      !starts_over && !was_torn -> whole == put_in);

  always_comb fact_starts_empty: assert (
      is_unused ->
    whole == '0 && put_in == '0 && taken_out == '0 && !was_torn &&
    taken_out_seen[0] == '0 && taken_out_seen[1] == '0 &&
    taken_out_seen[2] == '0 && taken_out_seen[3] == '0 &&
    taken_out_seen[4] == '0);

  ///////////////////
  // Binary counts //
  ///////////////////

  function automatic count_t to_gray(input count_t v);
    return v ^ (v >> 1);
  endfunction

  // Binary count that each Gray copy represents. A torn edge doesn't affect
  // these.
  count_t write_before_bin, write_seen_bin, write_seen_before_bin;
  count_t write_before_seen_bin;
  count_t [2:0] write_copy_bin;
  assign write_copy_bin[0] =
    write_copy[0] == write_seen || write_seen_bin == write_seen_before_bin ?
      write_seen_bin : write_before_seen_bin;
  always_ff @(posedge rx_clk or posedge starts_over) begin
    if (starts_over) write_before_bin <= '0;
    else if (word_taken && !torn) write_before_bin <= whole[PtrBits-1:0];
  end

  // Chip side keeps its copies through a restart of the write side, and
  // they shift out edge by edge
  always_ff @(posedge chip_clk or posedge read_reset) begin
    if (read_reset) begin
      write_seen_bin <= '0;
      write_seen_before_bin <= '0;
      write_before_seen_bin <= '0;
      write_copy_bin[2:1] <= '0;
    end else begin
      write_seen_bin <= whole[PtrBits-1:0];
      write_seen_before_bin <= write_seen_bin;
      write_before_seen_bin <= write_before_bin;
      write_copy_bin[2:1] <= write_copy_bin[1:0];
    end
  end

  count_t read_before_bin, read_seen_bin, read_seen_before_bin;
  count_t read_before_seen_bin;
  count_t [2:0] read_copy_bin;
  assign read_copy_bin[0] =
    read_copy[0] == read_seen || read_seen_bin == read_seen_before_bin ?
      read_seen_bin : read_before_seen_bin;
  wire read_bin_restarts = starts_over || !two_turns_done;
  always_ff @(posedge chip_clk or posedge read_bin_restarts) begin
    if (read_bin_restarts) read_before_bin <= '0;
    else if (word_leaves && !is_unused) read_before_bin <= read_count;
  end
  always_ff @(posedge rx_clk or posedge read_bin_restarts) begin
    if (read_bin_restarts) begin
      read_seen_bin <= '0;
      read_seen_before_bin <= '0;
      read_before_seen_bin <= '0;
      read_copy_bin[2:1] <= '0;
    end else begin
      read_seen_bin <= read_count;
      read_seen_before_bin <= read_seen_bin;
      read_before_seen_bin <= read_before_bin;
      read_copy_bin[2:1] <= read_copy_bin[1:0];
    end
  end

  // Torn count advances by one flop with each edge of the chip clock
  function automatic logic is_intact(input int flops);
    return !was_torn || int'(stop_age) <= flops;
  endfunction
  always_comb fact_write_bin: assert (
      two_turns_done ->
    (was_torn || write_gray == to_gray(whole[PtrBits-1:0]) &&
                 write_before == to_gray(write_before_bin)) &&
    (!is_intact(0) || write_seen == to_gray(write_seen_bin) &&
                      write_seen_before == to_gray(write_seen_before_bin) &&
                      write_before_seen == to_gray(write_before_seen_bin)));
  always_comb fact_read_bin: assert (
      two_turns_done ->
    read_gray == to_gray(read_count) &&
    read_before == to_gray(read_before_bin) &&
    read_seen == to_gray(read_seen_bin) &&
    read_seen_before == to_gray(read_seen_before_bin) &&
    read_before_seen == to_gray(read_before_seen_bin));
  for (genvar i = 0; i < 3; i++) begin : g_bin
    always_comb fact_write_copy_bin: assert (
      two_turns_done && is_intact(i) ->
      write_copy[i] == to_gray(write_copy_bin[i]));
    always_comb fact_read_copy_bin: assert (
      two_turns_done ->
      read_copy[i] == to_gray(read_copy_bin[i]));
  end

  ///////////
  // Order //
  ///////////

  // How far each count lies behind the write count, listed in the order in
  // which a word passes them, which is the path to the chip, the read count and
  // the return path
  localparam int Counts = 13;
  count_t behind[Counts];
  function automatic count_t get_behind(input count_t place);
    return whole[PtrBits-1:0] - place;
  endfunction
  localparam int WriteLast = 5;
  localparam int Read = 6;
  localparam int ReadLast = 12;
  always_comb begin
    behind[0] = get_behind(write_before_bin);
    behind[1] = get_behind(write_seen_bin);
    behind[2] = get_behind(write_before_seen_bin);
    behind[3] = get_behind(write_copy_bin[0]);
    behind[4] = get_behind(write_copy_bin[1]);
    behind[5] = get_behind(write_copy_bin[2]);
    behind[6] = get_behind(read_count);
    behind[7] = get_behind(read_before_bin);
    behind[8] = get_behind(read_seen_bin);
    behind[9] = get_behind(read_before_seen_bin);
    behind[10] = get_behind(read_copy_bin[0]);
    behind[11] = get_behind(read_copy_bin[1]);
    behind[12] = get_behind(read_copy_bin[2]);
  end

  // Single rule, as the proof of each part needs the others one step earlier
  wire order_holds = !two_turns_done || was_torn && has_stopped ||
    (behind[1] == '0 || behind[0] <= behind[1]) &&
    behind[1] <= behind[3] &&
    (write_seen_bin == write_seen_before_bin ||
     behind[1] <= behind[2] && behind[2] <= behind[4]) &&
    behind[3] <= behind[4] && behind[4] <= behind[5] &&
    behind[5] <= behind[6] &&
    (behind[6] == behind[8] ||
     behind[6] <= behind[7] && behind[7] <= behind[8]) &&
    behind[6] <= behind[8] && behind[8] <= behind[10] &&
    (read_seen_bin == read_seen_before_bin ||
     behind[8] <= behind[9] && behind[9] <= behind[11]) &&
    behind[10] <= behind[11] && behind[11] <= behind[12] &&
    behind[12] <= count_t'(DEPTH) &&
    (!valid_flop || behind[Read] != '0) &&
    (!valid_flop || !is_intact(2) || behind[Read] > behind[WriteLast]) &&
    (was_torn || !enq_ready || behind[ReadLast] < count_t'(DEPTH));
  always_comb fact_order: assert (
      order_holds);

  // Counts above wrap sooner than these two, but the queue never holds
  // enough for that to matter
  wire [PtrBits:0] held = whole - taken_out;
  always_comb fact_held: assert (
      two_turns_done && (!was_torn || !has_stopped) ->
    held == (PtrBits + 1)'(behind[Read]));

  logic drop_seen, drop_seen_before;
  always_ff @(posedge chip_clk or posedge chip_rst) begin
    if (chip_rst) begin
      drop_seen <= 1'b1;
      drop_seen_before <= 1'b1;
    end else begin
      drop_seen <= drop;
      drop_seen_before <= drop_seen;
    end
  end
  always_comb fact_drop_arrives: assert (
      chip_rst ||
      (stop_age < 3'd1 || drop_seen) && (stop_age < 3'd2 || drop_copy[0]) &&
      (stop_age < 3'd3 || drop_copy[1]) && (stop_age < 3'd4 || drop_copy[2]));

  always_comb fact_late_bits_known: assert (
      two_turns_done ->
    !read_moved_freely &&
    (!write_moved_freely || was_torn && stop_age != '0));
  always_comb fact_ages_end: assert (
      stop_age <= 3'd4 && chip_edges <= 4'd8 && rx_edges <= 4'd8 &&
    (rx_edges == '0 || chip_edges == 4'd8));

  // End of `drop` arrives ahead of the first word. As long as a flop still
  // shows the old `drop`, no word has reached that flop.
  wire none_leaves = !valid_flop && read_count == '0;
  wire none_at_last = none_leaves && write_copy_bin[2] == '0;
  wire none_at_second = none_at_last && write_copy_bin[1] == '0;
  always_comb fact_drop_ends_in_time: assert (
      two_turns_done ->
    (stop_age > 3'd0 || !drop_seen ||
     none_at_second && write_copy_bin[0] == '0 && write_seen_bin == '0) &&
    (stop_age > 3'd1 || !drop_seen_before ||
     none_at_second && write_seen_before_bin == '0) &&
    (stop_age > 3'd0 || !drop_copy[0] || none_at_second) &&
    (stop_age > 3'd1 || !drop_copy[1] || none_at_last) &&
    (stop_age > 3'd2 || !drop_copy[2] || none_leaves));

  // Words given to the chip match the words that have left the queue
  always_comb fact_stopped_by_restart: assert (
      !chip_rst && is_unused && chip_edges == 4'd8 ->
      received == passed_on && (!is_watching || is_past));
  always_comb fact_same_count: assert (
      !chip_rst && two_turns_done && !has_stopped ->
      received - passed_on == whole - taken_out);

  /////////////////////////
  // First restart edges //
  /////////////////////////

  // Read side takes three edges to see that the write side has restarted.
  // Until then it outputs the words still recorded on its side, which did
  // arrive. `drop` arrives with the first count that doesn't belong to a
  // received word.
  wire drops_early = chip_rst || two_turns_done ||
    drop && (has_stopped || 4'(stop_age) >= chip_edges);
  always_comb fact_drop_before_use: assert (drops_early);

  // First synchronizer is empty after a restart, and the contents of the
  // second one shift out
  wire writer_order_holds =
    (!writer_first_copy[2] || writer_first_copy[1]) &&
    (!writer_first_copy[1] || writer_first_copy[0]) &&
    (chip_edges < 4'd2 || !writer_copy[0] || writer_first_copy[2]) &&
    (chip_edges < 4'd3 || !writer_copy[1] || writer_copy[0]) &&
    (chip_edges < 4'd4 || !writer_copy[2] || writer_copy[1]);
  always_comb fact_writer_order: assert (chip_rst || writer_order_holds);
  wire writer_seen_holds = chip_rst || !two_turns_done || has_stopped ||
    writer_copy == '1 && writer_first_copy == '1;
  always_comb fact_writer_seen: assert (writer_seen_holds);

  wire [PtrBits:0] waiting = received - passed_on;

  // `drop` as sampled at the last edges of the chip clock, newest first. A
  // count that a restart changed has advanced no further than `drop`.
  logic [3:0] drop_found;
  always_ff @(posedge chip_clk or posedge chip_rst) begin
    if (chip_rst) drop_found <= '1;
    else drop_found <= {drop_found[2:0], drop};
  end

  // No path here may show more than its last two values
  wire drop_found_holds =
    drop_captured == drop_found[1:0] &&
    (!drop_copy[1] || |drop_found[2:1]) && (!drop_copy[2] || |drop_found[3:2]) &&
    (!clear_captured[0] || stop_age >= 3'd1) &&
    (!clear_captured[1] || stop_age >= 3'd2) &&
    (!clear_copy[1] || stop_age >= 3'd2) &&
    (!clear_copy[2] || stop_age >= 3'd3) &&
    (stop_age < 3'd1 || drop_found[0]) && (stop_age < 3'd2 || drop_found[1]) &&
    (stop_age < 3'd3 || drop_found[2]) && (stop_age < 3'd4 || drop_found[3]) &&
    (!(drop_found[0] && drop_found[1]) || drop_copy[0]) &&
    (!(drop_found[1] && drop_found[2]) || drop_copy[1]) &&
    (!(drop_found[2] && drop_found[3]) || drop_copy[2]);
  always_comb fact_drop_found: assert (chip_rst || drop_found_holds);

  count_t [2:0] known;
  logic [2:0] known_holds;
  for (genvar i = 0; i < 3; i++) begin : g_known
    assign known[i] = write_copy_bin[i] - read_count;
    assign known_holds[i] = &drop_found[i:0] ||
      write_copy[i] == to_gray(write_copy_bin[i]) &&
      (PtrBits + 1)'(known[i]) <= waiting &&
      (i == 2 || known[i] >= known[2]) && (i != 0 || known[0] >= known[1]) &&
      (!valid_flop || known[i] != '0);
  end

  // First flop may still change to the count before the last change
  wire count_t seen_known = write_seen_bin - read_count;
  wire count_t before_known = write_before_seen_bin - read_count;
  wire first_flop_holds = drop_found[0] ||
    !write_moved_freely && write_seen == to_gray(write_seen_bin) &&
    write_seen_before == to_gray(write_seen_before_bin) &&
    (PtrBits + 1)'(seen_known) <= waiting && seen_known >= known[1] &&
    (write_seen_bin == write_seen_before_bin ||
     write_before_seen == to_gray(write_before_seen_bin) &&
     is_one_before(write_before_seen, write_seen) &&
     before_known <= seen_known && before_known >= known[1]);

  // Read count restarts one clock after the last flop shows the write side
  // as down
  wire early_words_hold = chip_rst || two_turns_done || has_stopped ||
    (writer_copy[1] || drop_found[0]) && (writer_copy[2] || &drop_found[1:0]) &&
    (!valid_flop || waiting != '0 || drop_found == '1) &&
    waiting <= (PtrBits + 1)'(DEPTH) && first_flop_holds && known_holds == '1;
  always_comb fact_early_words: assert (early_words_hold);

  //////////////////
  // Watched word //
  //////////////////

  logic [PtrBits:0] watched_place;
  always_ff @(posedge rx_clk) if (watch_starts) watched_place <= whole;
  function automatic logic [PtrBits-2:0] to_slot(input count_t place);
    count_t gray = place ^ (place >> 1);
    return gray[PtrBits-2:0] ^ {gray[PtrBits-1], {(PtrBits - 2){1'b0}}};
  endfunction
  wire [PtrBits:0] watched_behind = whole - watched_place;
  wire watched_word_holds =
    !is_watching || is_past || has_stopped || !two_turns_done ||
      received - watched_count == watched_behind && watched_behind != '0 &&
      watched_behind <= whole - taken_out &&
      stored[to_slot(watched_place[PtrBits-1:0])] == watched_word &&
      (!valid_flop || read_count != watched_place[PtrBits-1:0] ||
       word_out == watched_word);
  always_comb fact_watched_word: assert (
      chip_rst || watched_word_holds);

  // Write side is seen as down until the stop, as its first flops take
  // three edges to fill again
  wire writer_in_use = waiting == '0 ||
    (writer_captured[0] || stop_age >= 3'd1) &&
    (writer_captured[1] && writer_copy[1] || stop_age >= 3'd2) &&
    (writer_copy[2] || stop_age >= 3'd3);
  wire writer_stays_down = has_stopped ||
    two_turns_done && writer_captured == '1 && first_captured == '1 ||
    !two_turns_done && writer_in_use &&
    (!first_captured[0] || chip_edges >= 4'd1) &&
    (!first_captured[1] || chip_edges >= 4'd2) &&
    (!writer_first_copy[1] || chip_edges >= 4'd2) &&
    (!writer_first_copy[2] || chip_edges >= 4'd3) &&
    (writer_captured[0] || !writer_first_copy[2] || stop_age >= 3'd3) &&
    (!writer_captured[0] || chip_edges == '0 || chip_edges >= 4'd4) &&
    (writer_copy[1] || writer_captured == '0) &&
    (writer_copy[2] || !writer_copy[1]);
  always_comb fact_writer_stays_down: assert (chip_rst || writer_stays_down);

  // `drop` may be low for less than a period of the chip clock. An edge that
  // still sampled it high captured no word, and neither did the flops after it.
  wire none_captured = !write_moved_freely && write_seen_bin == read_count &&
    write_seen_before_bin == read_count &&
    write_before_seen_bin == read_count &&
    write_seen == to_gray(read_count) &&
    write_seen_before == to_gray(read_count) &&
    write_before_seen == to_gray(read_count);
  logic [3:0] none_seen;
  for (genvar i = 0; i < 4; i++) begin : g_none
    logic [2:0] copy_clean;
    for (genvar k = 0; k < 3; k++) begin : g_copy
      assign copy_clean[k] = k < i ||
        write_copy_bin[k] == read_count &&
        write_copy[k] == to_gray(read_count);
    end
    assign none_seen[i] = stop_age > 3'(i) || !drop_found[i] ||
      copy_clean == '1 && !valid_flop &&
      (i != 0 || none_captured);
  end
  wire none_seen_holds = has_stopped || none_seen == '1 ||
    !two_turns_done && waiting == '0;
  always_comb fact_none_seen: assert (chip_rst || none_seen_holds);

  // Same while the read side still outputs words from before a restart.
  // This ends when the read side sees the write side down.
  wire [PtrBits:0] watched_offset = watched_count - passed_on;
  wire count_t early_place = read_count + watched_offset[PtrBits-1:0];
  wire early_watched_holds =
    !is_watching || is_past || has_stopped || two_turns_done ||
      watched_offset < waiting &&
      (!writer_copy[2] ||
       stored[to_slot(early_place)] == watched_word &&
       (!valid_flop || watched_offset != '0 || word_out == watched_word));
  always_comb fact_early_watched: assert (
      chip_rst || early_watched_holds);

  // Waiting word advances by one flop with each edge of the chip clock
  wire word_moves_on = waiting != '0 && two_turns_done && !is_unused &&
    wait_age <= 4'd5 && write_seen_bin != read_count && !drop_found[0] &&
    (wait_age < 4'd2 || write_seen_before_bin != read_count &&
                        write_copy_bin[0] != read_count && !drop_found[1]) &&
    (wait_age < 4'd3 || write_copy_bin[1] != read_count && !drop_found[2]) &&
    (wait_age < 4'd4 || write_copy_bin[2] != read_count && !drop_found[3] &&
                        !drop_copy[2]) &&
    (wait_age < 4'd5 || valid_flop);
  wire word_moves_holds = wait_age == '0 ||
    (drop ? wait_age <= 4'd5 && stop_age == '0 &&
            (!is_unused || !two_turns_done) : word_moves_on);
  always_comb fact_word_moves: assert (chip_rst || word_moves_holds);

  //////////
  // Room //
  //////////

  // Write side sees free space after at most as many of its edges as there
  // are flops on the path
  logic [4:0] knows_room;
  assign knows_room[0] =
    read_seen_bin == taken_out_seen[0][PtrBits-1:0];
  for (genvar i = 0; i < 3; i++) begin : g_room
    assign knows_room[i+1] =
      put_in - taken_out_seen[i+1] >= (PtrBits + 1)'(behind[i+10]);
  end
  assign knows_room[4] = enq_ready || is_unused ||
    put_in - taken_out_seen[4] >= (PtrBits + 1)'(DEPTH);
  logic [4:0] seen_is_recent;
  for (genvar i = 0; i < 5; i++) begin : g_recent
    assign seen_is_recent[i] =
      put_in - taken_out_seen[i] <= (PtrBits + 1)'(DEPTH + i);
  end
  wire late_read_known =
    put_in - taken_out_seen[1] >= (PtrBits + 1)'(behind[8]) &&
    (read_seen_bin == read_seen_before_bin ||
     put_in - taken_out_seen[1] >= (PtrBits + 1)'(behind[9]));
  wire room_holds = !is_in_use ||
    knows_room == '1 && seen_is_recent == '1 && late_read_known &&
    taken_out - taken_out_seen[0] <= (PtrBits + 1)'(DEPTH);
  always_comb fact_room: assert (
      room_holds);

endmodule

bind UcieRxQueueView ucie_rx_queue_facts u_facts (
  .starts_over(u_fv.starts_over),
  .is_unused(u_fv.is_unused),
  .was_torn(u_fv.was_torn),
  .torn(u_fv.torn),
  .stop_age(u_fv.stop_age),
  .word_taken(u_fv.word_taken),
  .has_stopped(u_fv.has_stopped),
  .two_turns_done(u_fv.turn_done[2]),
  .chip_edges(u_fv.turn_age[0]),
  .rx_edges(u_fv.turn_age[1]),
  .received(u_fv.received),
  .passed_on(u_fv.passed_on),
  .put_in(u_fv.put_in),
  .taken_out(u_fv.taken_out),
  .taken_out_seen('{u_fv.taken_out_before[0], u_fv.taken_out_before[1],
                    u_fv.taken_out_before[2], u_fv.taken_out_before[3],
                    u_fv.taken_out_before[4]}),
  .is_watching(u_fv.is_watching),
  .is_past(u_fv.is_past),
  .watch_starts(u_fv.watch && u_fv.word_taken && !u_fv.torn && !u_fv.rx_rst &&
                !u_fv.is_watching && !chip_rst),
  .watched_count(u_fv.watched_count),
  .watched_word(u_fv.watched_word),
  .stored(dut.queue.sink._GEN),
  .word_out(out_bits),
  .word_leaves(u_fv.word_leaves),
  .wait_age(u_fv.wait_age),
  .write_reset(dut.queue.source.reset),
  .read_reset(dut.queue.sink.reset),
  .count(dut.queue.source.widx_widx_bin),
  .write_gray(dut.queue.source.widx_gray),
  .read_count(dut.queue.sink.ridx_ridx_bin),
  .read_gray(dut.queue.sink.ridx_gray),
  .write_copy({{
    dut.queue.sink.widx_widx_gray.output_chain_5.sync_0,
    dut.queue.sink.widx_widx_gray.output_chain_4.sync_0,
    dut.queue.sink.widx_widx_gray.output_chain_3.sync_0,
    dut.queue.sink.widx_widx_gray.output_chain_2.sync_0,
    dut.queue.sink.widx_widx_gray.output_chain_1.sync_0,
    dut.queue.sink.widx_widx_gray.output_chain.sync_0}, {
    dut.queue.sink.widx_widx_gray.output_chain_5.sync_1,
    dut.queue.sink.widx_widx_gray.output_chain_4.sync_1,
    dut.queue.sink.widx_widx_gray.output_chain_3.sync_1,
    dut.queue.sink.widx_widx_gray.output_chain_2.sync_1,
    dut.queue.sink.widx_widx_gray.output_chain_1.sync_1,
    dut.queue.sink.widx_widx_gray.output_chain.sync_1}, {
    dut.queue.sink.widx_widx_gray.output_chain_5.sync_2,
    dut.queue.sink.widx_widx_gray.output_chain_4.sync_2,
    dut.queue.sink.widx_widx_gray.output_chain_3.sync_2,
    dut.queue.sink.widx_widx_gray.output_chain_2.sync_2,
    dut.queue.sink.widx_widx_gray.output_chain_1.sync_2,
    dut.queue.sink.widx_widx_gray.output_chain.sync_2}}),
  .read_copy({{
    dut.queue.source.ridx_ridx_gray.output_chain_5.sync_0,
    dut.queue.source.ridx_ridx_gray.output_chain_4.sync_0,
    dut.queue.source.ridx_ridx_gray.output_chain_3.sync_0,
    dut.queue.source.ridx_ridx_gray.output_chain_2.sync_0,
    dut.queue.source.ridx_ridx_gray.output_chain_1.sync_0,
    dut.queue.source.ridx_ridx_gray.output_chain.sync_0}, {
    dut.queue.source.ridx_ridx_gray.output_chain_5.sync_1,
    dut.queue.source.ridx_ridx_gray.output_chain_4.sync_1,
    dut.queue.source.ridx_ridx_gray.output_chain_3.sync_1,
    dut.queue.source.ridx_ridx_gray.output_chain_2.sync_1,
    dut.queue.source.ridx_ridx_gray.output_chain_1.sync_1,
    dut.queue.source.ridx_ridx_gray.output_chain.sync_1}, {
    dut.queue.source.ridx_ridx_gray.output_chain_5.sync_2,
    dut.queue.source.ridx_ridx_gray.output_chain_4.sync_2,
    dut.queue.source.ridx_ridx_gray.output_chain_3.sync_2,
    dut.queue.source.ridx_ridx_gray.output_chain_2.sync_2,
    dut.queue.source.ridx_ridx_gray.output_chain_1.sync_2,
    dut.queue.source.ridx_ridx_gray.output_chain.sync_2}}),
  .clear(clear),
  .clear_copy({dut.queue_io_deq_reset_REG_2, dut.queue_io_deq_reset_REG_1,
               dut.queue_io_deq_reset_REG}),
  .drop_copy({dut.dropHere, dut.dropHere_REG_1, dut.dropHere_REG}),
  .valid_flop(dut.queue.sink.valid_reg),
  .writer_copy({
    dut.queue.sink.source_valid.io_out_source_valid_0.output_chain.sync_0,
    dut.queue.sink.source_valid.io_out_source_valid_0.output_chain.sync_1,
    dut.queue.sink.source_valid.io_out_source_valid_0.output_chain.sync_2}),
  .writer_first_copy({
    dut.queue.sink.source_extend.io_out_source_valid_0.output_chain.sync_0,
    dut.queue.sink.source_extend.io_out_source_valid_0.output_chain.sync_1,
    dut.queue.sink.source_extend.io_out_source_valid_0.output_chain.sync_2}),
  .writer_says_up(dut.queue.sink.io_async_safe_widx_valid),
  .writer_first_rst(dut.queue.sink.source_extend.reset),
  .enq_ready(dut.queue.source.io_enq_ready_0),
  .reader_is_up(dut.queue.source.sink_ready),
  .writer_is_up(dut.queue.sink.source_ready),
  .*);
