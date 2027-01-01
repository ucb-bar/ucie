// Checks the CRC errors that software requests. The mask inverts bits in the
// CRC of the next flit. The flits are modeled by inputs that mark the end of a
// flit and the absence of one.

module crc_injection_fv (
  input logic clk,
  input logic flit_clk,
  input logic rst,
  input logic [1:0] enable,
  input logic [1:0] count,
  input logic has_flits,
  input logic is_raw,
  input logic busy,
  input logic free,
  input logic done,
  input logic [2:0] flip,

  // Setting as the flits read it, and whether they read it now
  input logic [3:0] held,
  input logic reads
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // No flit is in progress after the last beat of a flit
  assume_crc_injection_flit_done_only_when_injection_allowed: assume property (
    @(posedge flit_clk) done |-> free);

  localparam logic [1:0] SINGLE = 2'b00;
  logic [6:0] interval;
  always_comb begin
    unique case (count)
      2'b00: interval = 7'd1;
      2'b01: interval = 7'd8;
      2'b10: interval = 7'd16;
      2'b11: interval = 7'd64;
    endcase
  end

  ////////////////////
  // Time in rounds //
  ////////////////////
  // The two clocks have no ratio here, so time is counted in rounds. In each
  // round the control clock runs for some edges, and then the flit clock runs
  // past the end of a flit. One round carries a level across, and the next one
  // its answer.
  localparam int EDGES = 9;
  localparam int ROUNDS = 4;
  logic asks, answers;
  logic [3:0] clk_edges, flit_edges;
  logic past_flit;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {asks, clk_edges} <= '0;
    else if (asks == answers) begin
      if (clk_edges == 4'(EDGES)) {asks, clk_edges} <= {!asks, 4'd0};
      else clk_edges <= clk_edges + 4'd1;
    end
  end
  always_ff @(posedge flit_clk or posedge rst) begin
    if (rst) {answers, flit_edges, past_flit} <= '0;
    else if (asks != answers) begin
      if (past_flit) {answers, flit_edges, past_flit} <= {asks, 5'd0};
      else if (flit_edges < 4'(EDGES)) flit_edges <= flit_edges + 4'd1;
      else past_flit <= free;
    end
  end

  // Rounds since a change by software or the Link. The first round may be
  // partly over at the change.
  wire [5:0] setting = {enable, count, has_flits, is_raw};
  logic [5:0] setting_q;
  logic answers_q;
  logic [2:0] rounds;
  wire changed = setting != setting_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {setting_q, answers_q, rounds} <= '0;
    end else begin
      {setting_q, answers_q} <= {setting, answers};
      if (changed) rounds <= '0;
      else if (answers != answers_q && rounds != 3'(ROUNDS)) begin
        rounds <= rounds + 3'd1;
      end
    end
  end
  wire in_force = !changed && rounds == 3'(ROUNDS);

  /////////////////////////////
  // Number of inverted bits //
  /////////////////////////////
  // The numbers of bits that software has requested so far
  logic [3:0] asked;
  logic had_flits;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {asked, had_flits} <= '0;
    end else begin
      asked[enable] <= 1'b1;
      had_flits <= had_flits || has_flits;
    end
  end
  wire is_broken = flip != 0;

  assert_crc_injection_inverted_bits_match_enable: assert property (
    @(posedge flit_clk)
    is_broken |-> asked[$countones(flip)]);

  assert_crc_injection_one_to_three_bits_inverted: assert property (
      in_force && is_broken |-> $countones(flip) == enable
  );

  // Flits read the setting on a different clock, so it is stable while they
  // read
  assert_crc_injection_setting_stable_while_flits_read: assert property (
      ##1 reads || $past(reads) |-> $stable(held)
  );

  // Whole mask or none of it applies to a flit
  assert_crc_injection_inversion_stable_in_flit: assert property (
    @(posedge flit_clk)
    !free |=> $stable(flip));

  ////////////////////
  // Injected flits //
  ////////////////////
  // Good flits since a broken one, or since the setting took effect
  logic [6:0] good;
  logic after_broken;
  always_ff @(posedge flit_clk or posedge rst) begin
    if (rst) {good, after_broken} <= '0;
    else if (!in_force) {good, after_broken} <= '0;
    else if (done && is_broken) {good, after_broken} <= {7'd0, 1'b1};
    else if (done && good != '1) good <= good + 7'd1;
  end

  wire has_injection = has_flits && !is_raw && enable != 0;
  wire is_periodic = in_force && has_injection && count != SINGLE;

  assert_crc_injection_injection_interval_not_longer: assert property (
    @(posedge flit_clk)
    is_periodic && done && !is_broken |-> good < interval - 7'd1);

  assert_crc_injection_injection_interval_not_shorter: assert property (
    @(posedge flit_clk)
    is_periodic && is_broken && after_broken |-> good == interval - 7'd1);

  // Broken flits since software last wrote a new value, where each value
  // restarts the count. If injection was off before, no broken flit is left
  // over from another setting. If a single injection was set before, that one
  // can still be sent.
  logic from_off, from_single, only_single;
  logic busy_q;
  logic [1:0] broken, broken_before;
  wire starts = enable != 0 && {enable, count} != setting_q[5:2];
  always_ff @(posedge flit_clk or posedge rst) begin
    if (rst) broken <= '0;
    else if (done && is_broken) broken <= broken + 2'd1;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {from_off, from_single, only_single, broken_before} <= '0;
    else if (starts) begin
      from_off <= rounds == 3'(ROUNDS) && (setting_q[5:4] == 0 || !busy_q);
      from_single <= rounds == 3'(ROUNDS) && only_single && from_off;
      only_single <= count == SINGLE;
      broken_before <= broken;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) busy_q <= 1'b0;
    else busy_q <= busy;
  end
  wire [1:0] broken_since = broken - broken_before;
  wire is_single = enable != 0 && !starts && only_single && count == SINGLE;

  assert_crc_injection_single_injection_only_once: assert property (
    @(posedge flit_clk)
    is_single && from_off && broken_since == 2'd1 |-> !is_broken);

  assert_crc_injection_single_error_injected_once: assert property (
    @(posedge flit_clk)
    is_single && from_single && broken_since == 2'd2 |-> !is_broken);

  // Set once a flit was broken with the new number of bits
  logic has_come;
  always_ff @(posedge flit_clk or posedge starts or posedge rst) begin
    if (rst || starts) has_come <= 1'b0;
    else if (done && is_broken && $countones(flip) == enable) begin
      has_come <= 1'b1;
    end
  end

  assert_crc_injection_single_injection_happens: assert property (
      is_single && in_force && has_injection |-> is_broken || has_come
  );

  //////////////////
  // No injection //
  //////////////////
  assert_crc_injection_no_injection_when_disabled: assert property (
      in_force && enable == 0 |-> !is_broken && !busy
  );

  assert_crc_injection_not_busy_in_raw: assert property (is_raw |-> !busy);

  assert_crc_injection_raw_ends_injection: assert property (
    in_force && is_raw |-> !is_broken);

  assert_crc_injection_no_busy_without_flit_format: assert property (
      !had_flits && !has_flits |-> !is_broken && !busy
  );

  //////////
  // Busy //
  //////////
  assert_crc_injection_busy_rises_when_enabled: assert property (
    starts && has_injection |-> busy);

  assert_crc_injection_busy_while_injecting: assert property (
      is_broken && !is_raw |-> busy
  );

  assert_crc_injection_busy_held_while_periodic: assert property (
      has_injection && count != SINGLE |-> busy
  );

  // Link that goes down doesn't end it
  assert_crc_injection_busy_held_until_done: assert property (
      busy && enable != 0 && count != SINGLE ##1
      enable != 0 && count != SINGLE && !is_raw |-> busy
  );

  assert_crc_injection_busy_until_single_flit_sent: assert property (
      busy ##1 is_single && from_off && !is_raw && !busy |->
        broken_since == 2'd1
  );

  // Single flit was sent more than two rounds ago
  logic [1:0] rounds_after;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rounds_after <= '0;
    else if (changed || broken_since == 0) rounds_after <= '0;
    else if (answers != answers_q && rounds_after != '1) begin
      rounds_after <= rounds_after + 2'd1;
    end
  end

  assert_crc_injection_busy_falls_when_disabled: assert property (
      is_single && from_off && rounds_after == '1 |-> !busy
  );

  ////////////
  // Covers //
  ////////////
  for (genvar n = 1; n <= 3; n++) begin : g_bits
    cover_crc_injection_each_bit_count_injected: cover property (
      @(posedge flit_clk)
      done && $countones(flip) == n);
  end

  cover_crc_injection_second_periodic_injection: cover property (
    @(posedge flit_clk)
    is_periodic && count == 2'b01 && done && is_broken && after_broken);

  cover_crc_injection_second_single_injection: cover property (
      in_force && is_single && from_off && broken == 2'd2
  );

  // Software writes another number of bits without a 0 in between
  cover_crc_injection_single_error_restarted: cover property (
    @(posedge flit_clk)
    is_single && from_off && setting_q[5:4] == 2'd2 && done && is_broken &&
    broken == 2'd1);

  cover_crc_injection_setting_changed_while_busy: cover property (
      changed && busy && enable != 0 && setting_q[5:4] != 0
  );

  cover_crc_injection_busy_falls_when_disabled: cover property ($fell(busy));

  cover_crc_injection_format_lost_while_busy: cover property (
      busy && !has_flits && in_force
  );

endmodule

bind CrcInjectionView crc_injection_fv u_fv (
  .held({dut.held_enable, dut.held_count}),
  .reads(dut._level_io_out || dut.on), .*);
