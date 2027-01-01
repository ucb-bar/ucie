// One direction of the wires between the dies, at both ends of the channel. The
// interface only measures. The edges are too fast for the monitor to handle one
// by one, so the running totals are kept here.
interface link_if;
  import link_agent_pkg::*;

  localparam int LANES    = LINK_DATA_LANES;
  localparam int GROUP_UI = 8;

  // At the sender's bumps
  wire [LANES-1:0] tx_data;
  wire             tx_valid;
  wire             tx_track;
  wire             tx_clk_p;
  wire             tx_clk_n;
  wire             tx_sb_clk;
  wire             tx_sb_data;

  // At the receiver's bumps, after the channel
  logic [LANES-1:0] rx_data    = '0;
  logic             rx_valid   = 1'b0;
  logic             rx_track   = 1'b0;
  logic             rx_clk_p   = 1'b0;
  logic             rx_clk_n   = 1'b0;
  logic             rx_sb_clk  = 1'b0;
  logic             rx_sb_data = 1'b0;

  // Open data wires at the receiver's end, and a package that reverses the
  // order of the data wires
  bit [LANES-1:0] broken  = '0;
  bit             crossed = 1'b0;

  // Link of 8 Lanes reverses only these Lanes
  bit               crossed_x8 = 1'b0;

  // Data wires that currently carry the wrong level
  bit [LANES-1:0] noise = '0;
  bit             noise_valid;

  // Valid at the receiver's end as the die sent it
  logic sent_valid = 1'b0;
  bit   skip_clk;
  bit   skip_track;

  // Clock pair keeps its present levels
  bit               stop_clk;

  // The two wires of the pair are swapped at the receiver
  bit               flip_clk;

  // Clock gets one more cycle ahead of this many high parks, at this UI
  int unsigned extra_left;
  int unsigned extra_made;
  realtime     extra_ui;

  // Error injection, off unless a test enables it
  bit               cut_valid  = 1'b0;

  // Valid is undriven regardless of the die
  bit          loose_valid;
  sb_edit_t    sb_edit = '0;
  int unsigned sb_edits_asked;
  int unsigned sb_edits_made;

  // Patterns of the testbench. Each replaces the next pattern that the die
  // sends
  link_pattern_t pattern;
  int unsigned   patterns_asked;
  int unsigned   patterns_sent;

  function automatic void send_pattern(link_pattern_t wanted);
    pattern = wanted;
    patterns_asked++;
  endfunction

  // Testbench forwards each sideband packet itself, up to the first one
  // that matches, and inserts these packets between them
  bit               sb_relay;

  // Low bits after each forwarded packet, the minimum of the spec
  int               sb_gap_bits = 32;

  // Pause of the sender between a header and its data, for this many of the
  // next packets with data. The spec has no maximum for it.
  realtime     sb_split_time;
  int unsigned sb_splits;
  bit          sb_in_split;
  bit          sb_stop;

  // Packets after the matching ones are forwarded
  bit               sb_let_pass;

  // Every packet is lost. A checker that needs the packets sent by the die
  // reads them here, as none reaches the wires to the remote.
  bit      sb_lose;
  sb_raw_t sb_lost [$];

  // Counts the packets at the pins of the sender, each at its last bit, and
  // holds the header of the last one
  int unsigned               tx_packets;
  logic [SB_PACKET_BITS-1:0] tx_header;

  // Sending die has no power, so its sideband wires are low
  bit                        sb_dead;

  // Sideband arrives this much later
  int unsigned               sb_late_ns;
  bit                        sb_stopped;
  logic [SB_PACKET_BITS-1:0] sb_stopped_header;
  logic [SB_PACKET_BITS-1:0] sb_stop_match = '0;
  logic [SB_PACKET_BITS-1:0] sb_stop_care  = '0;
  sb_raw_t                   sb_extra [$];

  // Removes and counts each matching packet. Used for an answer to a request
  // that the remote never sent.
  bit                        sb_drop;
  logic [SB_PACKET_BITS-1:0] sb_drop_match = '0;
  logic [SB_PACKET_BITS-1:0] sb_drop_care  = '0;
  int unsigned               sb_dropped;
  sb_raw_t                   sb_dropped_last;

  // Resets of the sending die that may have cut a packet
  int unsigned sb_cuts;

  function automatic void drop_packets(
    logic [SB_PACKET_BITS-1:0] match, logic [SB_PACKET_BITS-1:0] care
  );
    sb_drop_match = match;
    sb_drop_care  = care;
    sb_dropped    = 0;
    sb_drop       = 1;
    relay_packets();
  endfunction

  // Without a care mask all following packets are held
  function automatic void hold_packets(
    logic [SB_PACKET_BITS-1:0] match = '0,
    logic [SB_PACKET_BITS-1:0] care  = '0
  );
    sb_stop_match = match;
    sb_stop_care  = care;
    sb_let_pass   = 0;
    sb_stop       = 1;
    sb_relay      = 1;
  endfunction

  // Holds no packet, but lets the testbench insert packets
  function automatic void relay_packets();
    sb_stop  = 0;
    sb_relay = 1;
  endfunction

  // Counts down to 0 as the packets pass
  function automatic void split_packets(int unsigned count, realtime pause);
    sb_split_time = pause;
    sb_splits     = count;
    relay_packets();
  endfunction

  function automatic void lose_packets();
    sb_lose  = 1;
    sb_relay = 1;
  endfunction

  function automatic void release_packets();
    sb_splits = 0;
    sb_lose   = 0;
    sb_stop   = 0;
    sb_drop   = 0;
    sb_relay  = 0;
  endfunction

  function automatic void edit_packet(sb_edit_t edit);
    sb_edit = edit;
    sb_edits_asked++;
  endfunction

  // Cancels an edit whose packet was never sent
  function automatic void drop_edit();
    sb_edits_asked = sb_edits_made;
  endfunction

  modport channel (
    input  broken, crossed, crossed_x8, noise, noise_valid, skip_clk,
           skip_track, stop_clk, flip_clk, extra_ui, cut_valid, loose_valid,
           sb_edit, sb_edits_asked, pattern, patterns_asked,
           sb_relay, sb_split_time, sb_gap_bits, sb_stop, sb_let_pass, sb_lose,
           sb_dead, sb_late_ns,
           sb_stop_match, sb_stop_care, sb_drop, sb_drop_match, sb_drop_care,
           tx_data, tx_valid, tx_track, tx_clk_p, tx_clk_n, tx_sb_clk,
           tx_sb_data,
    output rx_data, rx_valid, rx_track, rx_clk_p, rx_clk_n, rx_sb_clk,
           rx_sb_data, sent_valid, sb_edits_made, sb_stopped, sb_stopped_header,
           patterns_sent, tx_header,
    ref    extra_left, extra_made, tx_packets, sb_extra, sb_lost, sb_dropped, sb_dropped_last,
           sb_splits, sb_in_split, sb_cuts
  );

  // Data Lanes, then Valid, then Track
  wire [LINK_LANES-1:0] lanes = {rx_track, rx_valid, rx_data};

  // Totals since the monitor last cleared them
  link_stats_t stats;

  logic    clk_level   = 1'b0;
  logic    valid_level = 1'b0;
  logic    old_clk_p;
  logic    new_clk_p   = 1'b0;
  realtime t_clk_p;
  logic    old_clk_n;
  logic    new_clk_n   = 1'b0;
  realtime t_clk_n;
  realtime t_clk;
  realtime t_lane [LINK_LANES];
  int      burst_edges;
  int      burst_groups;

  // While the clock is parked, this is the time of its last edge
  realtime t_first_edge;
  realtime t_first_valid;
  realtime t_last_valid;
  realtime t_sent_valid;

  // Rising edges of Valid, one for each group of 8 UI
  longint unsigned valid_groups;

  // Pattern since the last clear, as bursts of groups of 8 UI
  int      sent_groups;
  int      sent_bursts;
  realtime shortest_gap;
  realtime longest_gap;
  realtime t_last_group;

  // Number of clock stops after data since the pattern began, and the UI of
  // clock between the last group of 8 UI and the stop. A high park holds back
  // the last edge.
  int unsigned rests;
  realtime     t_pattern;
  int          least_postamble;
  int          most_postamble;

  // Set by a test that disables Valid, as no pattern is expected then. If
  // anything else cuts Valid, it remains an error.
  bit cut_wanted;
  bit cut_in_pattern;
  function automatic void cut(bit enable);
    cut_valid  = enable;
    cut_wanted = enable;
    cut_in_pattern |= enable;
  endfunction

  function automatic void clear_pattern();
    cut_in_pattern  = cut_wanted;
    sent_groups     = 0;
    sent_bursts     = 0;
    shortest_gap    = 0;
    longest_gap     = 0;
    t_pattern       = $realtime;
    rests           = 0;
    least_postamble = 0;
    most_postamble  = 0;
  endfunction

  // First edge of a pattern ends the idle time after the previous one,
  // which isn't counted here
  function automatic void count_rest(int edges, int groups, logic level);
    int postamble = edges - groups * GROUP_UI + (level === 1'b1);
    if (groups == 0 || t_clk < t_pattern) return;
    if (rests == 0 || postamble < least_postamble) least_postamble = postamble;
    if (rests == 0 || postamble > most_postamble)  most_postamble  = postamble;
    rests++;
  endfunction

  // At the end of a pattern the last idle time has no ending edge yet
  function automatic void count_open_rest();
    link_gap_t gap;
    if (open_gap(gap)) count_rest(gap.burst_edges, gap.burst_groups,
                                  gap.level_p);
  endfunction

  // Two groups of one burst are exactly 8 UI apart. The gap between bursts
  // isn't counted.
  function automatic void count_group(realtime current_time, realtime ui);
    realtime gap = current_time - t_last_group - GROUP_UI * ui;
    if (sent_groups == 0 || gap > ui / 2) begin
      if (sent_groups > 0) begin
        if (shortest_gap == 0 || gap < shortest_gap) shortest_gap = gap;
        if (gap > longest_gap) longest_gap = gap;
      end
      sent_bursts++;
    end
    sent_groups++;
    t_last_group = current_time;
  endfunction

  // Track compared with the clock. A pattern on Track has the clock's level at
  // every edge, or the opposite level if the clock is one UI away.
  longint unsigned track_right;
  longint unsigned track_opposite;
  realtime         track_last_wrong;
  longint unsigned track_edges;

  // Gap that is being timed, and the gaps that the monitor hasn't read yet
  realtime   last_ui;

  // Length of the last low and the last high clock phase. An analog PHY makes
  // one longer than the other, so only their sum gives the UI.
  realtime   half [2];

  // Time between the last two edges, used while the UI isn't known
  realtime   guess;
  bit        after_gap;
  link_gap_t gaps [$];

  // Times at which the clock and Track last began to run, and the last edge of
  // Track. A change to or from high impedance isn't an edge.
  realtime clk_run_start;
  realtime track_run_start;
  realtime t_track;
  logic    track_level = 1'b0;

  function automatic void clear_stats();
    stats = '{default: 0};
    foreach (stats.lead[i]) begin
      stats.lead[i] = LINK_NO_MARGIN;
      stats.lag[i]  = LINK_NO_MARGIN;
    end
    stats.start = $realtime;
  endfunction

  // Returns whether the last edge is longer ago than any UI
  function automatic bit clock_rests();
    return $realtime - t_clk > LINK_PARK_UI * last_ui;
  endfunction

  // Clock edges since Valid last rose, for a clock that has to stop, and the
  // number at which it is reported
  int unsigned idle_edges;
  int unsigned idle_limit;

  // Edge up to which the clock had to run without Valid
  int unsigned idle_from;

  // Same count at the last rising edge of Valid, for a burst with an early
  // Valid
  int unsigned idle_before;

  // Selects which of two consecutive UI an edge ends, as they can differ in
  // length
  bit half_index;
  bit ran_on;

  // At a quarter of the rate the clock has two phases, with N one UI after P. N
  // is then still low when P rises, while at half the rate N is high up to that
  // edge and the two only differ by a small skew. The spec uses the quarter
  // rate only above 16 GT/s, and P runs alone in the first tests.
  bit      over_16g;
  bit      quarter;
  realtime t_edge_p;
  realtime t_edge_n;
  logic    level_n = 1'b0;

  // N with a small delay, as the two can switch in either order
  logic    late_n;
  always @(rx_clk_n) late_n <= #(LINK_PHASE_LEAST) rx_clk_n;

  // Each edge that samples a UI, which is every edge of P and with two phases
  // also every edge of N. A change through an unknown level is one edge. Two
  // phases that were parked high fall together, which is one event here.
  always @(rx_clk_p) if (rx_clk_p === ~clk_level) begin
    clk_level = rx_clk_p;
    if (clk_level) quarter = over_16g && late_n === 1'b0;
    t_edge_p = $realtime;
    if (!quarter || $realtime - t_edge_n > LINK_PHASE_LEAST) clock_edge();
  end
  always @(rx_clk_n) if (rx_clk_n === ~level_n) begin
    level_n  = rx_clk_n;
    t_edge_n = $realtime;
    if (quarter && $realtime - t_edge_p > LINK_PHASE_LEAST) clock_edge();
  end

  function automatic void clock_edge();
    realtime current_time, ui;
    bit      early, behind;
    current_time = $realtime;
    ui           = current_time - t_clk;
    if (ui > LINK_REST) clk_run_start = current_time;

    // Valid can rise before the first edge that samples it. If the sender
    // didn't drive this, it is a wrong UI that the test injected in the idle
    // time. It starts no burst and doesn't belong to the previous one.
    behind = t_last_valid > t_clk;
    early  = behind && t_sent_valid > t_clk;
    if (last_ui > 0 && (ui > LINK_PARK_UI * last_ui ||
                        ui < LINK_RUNT_UI * last_ui))
      gaps.push_back('{start: t_clk, length: ui, level_p: p_before(current_time),
                       level_n: n_before(current_time), last_ui: last_ui,
                       burst_edges: burst_edges,
                       burst_groups: burst_groups - behind,
                       idle_edges: behind ? idle_before : idle_edges,
                       lead: t_first_valid - t_first_edge});
    if (last_ui > 0 && ui > LINK_PARK_UI * last_ui) begin
      count_rest(burst_edges, burst_groups - behind, p_before(current_time));
      start_burst(current_time, early);
      stats.gaps++;
      after_gap = 1;
    end else if (ui < LINK_RUNT_UI * last_ui) begin
      // If this counted as a UI, every later one would look like a gap
      stats.runts++;
    end else if (after_gap) begin
      after_gap = 0;
    end else if (last_ui == 0 && !(guess > ui / LINK_PARK_UI &&
                                   guess < ui * LINK_PARK_UI)) begin
      guess = ui;
    end else begin
      half[half_index] = ui;
      last_ui = half[~half_index] > 0 ? (half[0] + half[1]) / 2 : ui;
      stats.ui_sum += ui;
      stats.ui_count++;
      if (stats.ui_min == 0 || ui < stats.ui_min) stats.ui_min = ui;
      if (ui > stats.ui_max) stats.ui_max = ui;
    end
    foreach (t_lane[i])
      if (t_lane[i] > stats.start && current_time - t_lane[i] < stats.lead[i])
        stats.lead[i] = current_time - t_lane[i];
    if (rx_track === rx_clk_p) track_right++;
    else track_last_wrong = current_time;
    if (rx_track === ~rx_clk_p) track_opposite++;
    stats.clk_edges++;
    burst_edges++;
    t_clk = current_time;

    // Reported once, as the clock may never stop
    idle_edges++;
    if (idle_limit > 0 && idle_edges >= idle_from + idle_limit) ran_on = 1;
    half_index = ~half_index;
  endfunction

  for (genvar i = 0; i < LINK_LANES; i++) begin : g_lane
    always @(lanes[i]) begin
      // Change to or from high impedance isn't a data edge
      if (!$isunknown(lanes[i])) begin
        t_lane[i] = $realtime;
        stats.toggles[i]++;
        if (t_clk > stats.start && t_lane[i] - t_clk < stats.lag[i])
          stats.lag[i] = t_lane[i] - t_clk;
      end
    end
  end

  always @(rx_track) if (!$isunknown(rx_track)) track_edges++;

  always @(rx_track) if (rx_track === ~track_level) begin
    track_level = rx_track;
    if ($realtime - t_track > LINK_REST) track_run_start = $realtime;
    t_track = $realtime;
  end

  // Lanes switch one after the other in the same time step, so a change is
  // sampled as a whole a little later
  wire [LINK_DRIVERS-1:0] drivers =
    {tx_clk_n, tx_clk_p, tx_track, tx_valid, tx_data};
  logic [LINK_DRIVERS-1:0] released;
  lane_drive_t             drives      [$];
  localparam int           MANY_DRIVES = 64;
  lane_drive_t             past_drives [$];

  always_comb foreach (released[i]) released[i] = drivers[i] === 1'bz;

  // Returns where these Lanes of the transmitter arrive, as a test can cross
  // the wires
  function automatic logic [LANES-1:0] across(logic [LANES-1:0] lanes);
    if (!crossed) return lanes;
    foreach (across[i])
      across[i] = !crossed_x8     ? lanes[LANES-1-i] :
                  i < LANES / 2   ? lanes[LANES/2-1-i] : lanes[i];
  endfunction

  always @(released) begin
    #(1ps);
    drives.push_back('{moment: $realtime, released: released});
    past_drives.push_back(drives[$]);
    if (past_drives.size() > MANY_DRIVES) void'(past_drives.pop_front());
  end

  // Returns the Lanes that were released shortly before this moment
  function automatic logic [LINK_DRIVERS-1:0] released_at(realtime moment);
    released_at = '1;
    foreach (past_drives[i])
      if (past_drives[i].moment <= moment)
        released_at = past_drives[i].released;
  endfunction

  // Sender's Lanes between its frames. Valid begins a frame of 8 UI, and
  // the data may be slightly ahead of it or behind it. The checker of the
  // training states defines which Lanes have to be low.
  localparam real        FRAME_SPAN_UI = 8.5;
  localparam realtime    SLOWEST_UI    = 250ps;
  logic [LINK_LANES-1:0] low_lanes     = '0;
  logic [LINK_LANES-1:0] not_low;
  logic [LINK_LANES-1:0] stray;
  bit                    in_frame;
  realtime               frame_start;
  lane_stray_t           strays [$];

  function automatic realtime ui_or_slowest();
    return last_ui > 0 ? last_ui : SLOWEST_UI;
  endfunction

  always @(posedge tx_valid) if (tx_valid === 1'b1) frame_start = $realtime;
  always begin
    realtime start, left;
    @(posedge tx_valid iff tx_valid === 1'b1);
    in_frame = 1;
    do begin
      start = frame_start;

      // Block above may not have processed this edge yet, so the time can
      // already have ended. The wait of zero time lets that block run first.
      left = start + FRAME_SPAN_UI * ui_or_slowest() - $realtime;
      #(left > 0 ? left : 0);
    end while (frame_start != start);
    in_frame = 0;
  end

  always_comb begin
    foreach (not_low[i])
      not_low[i] = drivers[i] !== 1'b0 && drivers[i] !== 1'bz;
    stray = not_low & low_lanes;
    if (in_frame) stray &= 1 << LINK_TRACK;
  end
  always @(stray) if (stray != 0) begin
    automatic lane_stray_t seen = '{moment: $realtime, lanes: stray};
    fork
      begin
        #(ui_or_slowest());

        // Data directly ahead of a frame belongs to it, but Track doesn't
        if (frame_start >= seen.moment) seen.lanes &= 1 << LINK_TRACK;
        if (seen.lanes != 0 && low_lanes != 0) strays.push_back(seen);
      end
    join_none
  end

  // Patterns of the first three mainband steps, at the sender. No message
  // starts them there, unlike every later test.
  localparam realtime CLK_PERIOD = 2 * SLOWEST_UI;
  localparam int      CLK_WIRES  = 3;
  clk_pattern_t       clk_pattern [CLK_WIRES];
  valid_pattern_t     valid_pattern;

  function automatic void clear_init_patterns();
    clk_pattern   = '{default: '{default: 0}};
    valid_pattern = '{default: 0};
  endfunction

  wire [CLK_WIRES-1:0] clk_wires = {tx_track, tx_clk_n, tx_clk_p};
  for (genvar i = 0; i < CLK_WIRES; i++) begin : g_clk_wire
    // The simulator reports a change to high impedance as an edge, which
    // doesn't count here
    always @(posedge clk_wires[i])
      if (clk_wires[i] === 1'b1) clk_pattern[i].last_rise = $realtime;
    always @(negedge clk_wires[i]) if (clk_wires[i] === 1'b0) fall_of(i);
  end

  function automatic void fall_of(int wire_index);
    clk_pattern_t clock_pattern = clk_pattern[wire_index];
    realtime      high          = $realtime - clock_pattern.last_rise;
    realtime      rest          = $realtime - clock_pattern.last_fall;
    if (clock_pattern.last_rise > 0 && high > clock_pattern.longest_high)
        clock_pattern.longest_high = high;
    if (clock_pattern.bursts == 0 || rest > 1.5 * CLK_PERIOD) begin
      if (clock_pattern.bursts > 0) begin
        end_burst(clock_pattern);
        if (clock_pattern.shortest_rest == 0 || rest < clock_pattern.shortest_rest)
          clock_pattern.shortest_rest = rest;
        if (rest > clock_pattern.longest_rest) clock_pattern.longest_rest = rest;
      end
      clock_pattern.bursts++;
      clock_pattern.cycles = 0;
    end
    clock_pattern.cycles++;
    clock_pattern.last_fall = $realtime;
    clk_pattern[wire_index] = clock_pattern;
  endfunction

  function automatic void end_burst(ref clk_pattern_t clock_pattern);
    if (clock_pattern.fewest == 0 || clock_pattern.cycles < clock_pattern.fewest)
        clock_pattern.fewest = clock_pattern.cycles;
    if (clock_pattern.cycles > clock_pattern.most) clock_pattern.most = clock_pattern.cycles;
  endfunction

  always @(posedge tx_valid) if (tx_valid === 1'b1) begin
    automatic realtime period = $realtime - valid_pattern.last_rise;
    if (valid_pattern.frames > 0) begin
      if (valid_pattern.shortest_period == 0 ||
          period < valid_pattern.shortest_period)
        valid_pattern.shortest_period = period;
      if (period > valid_pattern.longest_period)
        valid_pattern.longest_period = period;
    end
    valid_pattern.frames++;
    valid_pattern.last_rise = $realtime;
  end
  always @(negedge tx_valid)
    if (tx_valid === 1'b0 && valid_pattern.frames > 0) begin
    automatic realtime high = $realtime - valid_pattern.last_rise;
    if (valid_pattern.shortest_high == 0 || high < valid_pattern.shortest_high)
      valid_pattern.shortest_high = high;
    if (high > valid_pattern.longest_high) valid_pattern.longest_high = high;
  end
  always @(tx_clk_p) if (!$isunknown(tx_clk_p)) valid_pattern.clk_edges++;

  // Lanes that a test opened. A Lane lost in any other way is no reason for a
  // narrow link. A test that makes Lanes fail or repairs them in another way
  // has to judge the width itself.
  bit [LANES-1:0] opened;
  bit             width_by_test;
  function automatic void open_lanes(bit [LANES-1:0] which);
    broken = which;
    opened = which;
  endfunction

  function automatic void start_burst(realtime current_time, bit early);
    burst_edges  = 0;
    burst_groups = early;
    t_first_edge = current_time;
    if (early) t_first_valid = t_last_valid;
  endfunction

  // Returns the current gap, which no edge has ended yet, if the clock is
  // parked. After a high park the falling clock edge only leads into the next
  // burst.
  function automatic bit open_gap(output link_gap_t gap);
    gap = '{start: t_clk, length: $realtime - t_clk, level_p: rx_clk_p,
            level_n: rx_clk_n, last_ui: last_ui, burst_edges: burst_edges,
            burst_groups: burst_groups, idle_edges: idle_edges,
            lead: t_first_valid - t_first_edge};
    return !after_gap && last_ui > 0 && gap.length > LINK_PARK_UI * last_ui;
  endfunction

  // Eight clock cycles after the last group
  function automatic int least_postamble_ui();
    return quarter ? 32 : 16;
  endfunction

  // N usually switches together with P, in either order
  always @(rx_clk_n) begin
    old_clk_n = new_clk_n;
    new_clk_n = rx_clk_n;
    t_clk_n   = $realtime;
  end

  always @(rx_clk_p) begin
    old_clk_p = new_clk_p;
    new_clk_p = rx_clk_p;
    t_clk_p   = $realtime;
  end

  function automatic logic p_before(realtime moment);
    return t_clk_p == moment ? old_clk_p : new_clk_p;
  endfunction

  function automatic logic n_before(realtime moment);
    return t_clk_n == moment ? old_clk_n : new_clk_n;
  endfunction

  always @(posedge sent_valid) t_sent_valid = $realtime;

  // Undriven Valid that settles low isn't the end of a burst
  always @(rx_valid) begin
    if (valid_level === 1'b0 && rx_valid === 1'b1) begin
      if (burst_groups == 0) t_first_valid = $realtime;
      t_last_valid = $realtime;
      valid_groups++;
      idle_before = idle_edges;
      idle_edges  = 0;
      idle_from   = 0;
      ran_on      = 0;
      count_group($realtime, last_ui);
      burst_groups++;
    end
    valid_level = rx_valid;
  end

  // Used at the start of a training and at a change of rate, both with the
  // clock off. The drivers can turn on with an edge long before the clock runs,
  // so only two phases of about the same length give the UI.
  function automatic void forget_ui();
    last_ui   = 0;
    half      = '{default: 0};
    guess     = 0;
    after_gap = 1;
  endfunction

  initial begin
    clear_stats();
    forget_ui();
  end
endinterface
