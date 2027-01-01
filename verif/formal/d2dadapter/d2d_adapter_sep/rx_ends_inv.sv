// Proof helpers for the end of the Rx handshake of FDI with separate clocks.
// While the receive clock runs, the gate receives its answer over it within a
// few activity pulses of the clock watch. Once the clock has stopped, the watch
// reports it. The handshake therefore ends in a bounded time either way, and
// nothing here requires the clock to run.
module rx_ends_inv #(
  // Number of quiet clocks after which the receive clock counts as parked
  parameter int QUIET
) (
  input logic clk,
  input logic rst,

  // Start of the rule, and the signals that end its wait
  input logic rx_open,
  input logic given,
  input logic link_down,
  input logic in_error,
  input logic req,
  input logic rdi_state,

  // Requester has started to close and doesn't reopen
  input logic closing,

  // From the clock watch and the gate
  input logic alive,
  input logic [$clog2(QUIET + 1)-1:0] quiet,
  input logic says_parked,
  input logic gate_parked,
  input logic gate_active,
  input logic gate_echo,
  input logic wanted
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // The most activity pulses that the gate needs, to open and to shut
  localparam int SIGNS = 8;

  // Clocks from the last quiet one to the end
  localparam int LEFT = 4;
  localparam int BUDGET = QUIET + LEFT + 1;
  localparam int W = $clog2((SIGNS + 1) * BUDGET + 1);

  // Time counts only once the Protocol Layer has answered, as its answer
  // has no time limit
  wire waits = req && rdi_state && closing;
  logic [$clog2(SIGNS + 2)-1:0] signs;
  logic [2:0] stands;
  logic [W-1:0] age, budget;
  wire is_quiet = quiet == $bits(quiet)'(QUIET);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {signs, stands, age, budget} <= '0;
    else if (!waits) begin
      {signs, stands, age, budget} <= '0;
    end else begin
      if (age != '1) age <= age + 1'b1;
      if (alive) begin
        stands <= '0;
        if (signs != $bits(signs)'(SIGNS + 1)) begin
          signs <= signs + 1'b1;
          budget <= budget + W'(BUDGET);
        end
      end else if (is_quiet && stands != '1) stands <= stands + 1'b1;
    end
  end

  // Requester starts to close one clock after the Link went down. A Link
  // that goes down stays down for that long, or an error ends the start.
  logic was_down;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_down <= 1'b1;
    else was_down <= link_down;
  end

  assert_rx_ends_inv_receive_end_stays: assert property (
      rx_open && !was_down |=> link_down || in_error
  );

  assert_rx_ends_inv_receive_end_closes: assert property (
      rx_open && was_down |=> waits || !req
  );

  assert_rx_ends_inv_receive_end_holds: assert property (waits |=> waits || !req);

  // Path of the watch there and back is the longer one, so by the third
  // activity pulse since the gate moved its answer has arrived. The gate moves
  // at most twice, to open and to shut.
  localparam int ANSWERED = 3;
  logic gate_was;
  logic [2:0] since;
  wire moved = gate_active != gate_was;
  wire [2:0] so_far = moved ? 3'd0 : since;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {gate_was, since} <= '0;
    end else begin
      gate_was <= gate_active;
      since <= so_far + 3'(alive && so_far <= 3'(ANSWERED));
    end
  end

  assert_rx_ends_inv_receive_end_answer: assert property (
      so_far >= 3'(ANSWERED) |-> gate_echo == gate_active
  );

  assert_rx_ends_inv_receive_end_open: assert property (
      waits && gate_active |-> signs <= $bits(signs)'(so_far)
  );

  assert_rx_ends_inv_receive_end_shut: assert property (
      waits && !gate_active |->
        signs <= $bits(signs)'(so_far) + $bits(signs)'(ANSWERED + 1)
  );

  assert_rx_ends_inv_receive_end_moves: assert property (
      waits |-> so_far <= 3'(ANSWERED + 1)
  );

  assert_rx_ends_inv_receive_end_signs: assert property (
      waits |-> signs <= $bits(signs)'(SIGNS)
  );

  assert_rx_ends_inv_receive_end_quiet: assert property (quiet <= $bits(quiet)'(QUIET));

  assert_rx_ends_inv_receive_end_counts: assert property (##1 quiet ==
    ($past(alive) ? '0 : $past(is_quiet) ? $past(quiet) :
      $past(quiet) + 1'b1));

  assert_rx_ends_inv_receive_end_wanted: assert property (closing |-> !wanted);

  // Once the clock has stopped it is reported as parked, the gate shuts and the
  // request ends
  assert_rx_ends_inv_receive_end_stands: assert property (waits |->
    (stands == 3'd0 || is_quiet) && stands <= 3'(LEFT) &&
    (stands < 3'd1 || says_parked) && (stands < 3'd2 || gate_parked) &&
    (stands < 3'd3 || !gate_active));

  assert_rx_ends_inv_receive_end_age: assert property (
      waits |-> age <= budget + W'(quiet) + W'(stands)
  );

  assert_rx_ends_inv_receive_end_budget: assert property (
      waits |-> budget <= W'(SIGNS * BUDGET)
  );

  assert_rx_ends_inv_receive_end_ends: assert property (
      waits |-> age < W'((SIGNS + 1) * BUDGET)
  );

  // Error on RDI ends the start
  assert_rx_ends_inv_receive_end_gone: assert property (in_error |=> !given);

  // Age rises for as long as the handshake waits, so each of its bits
  // toggles again and again, each one because the bit below does. The top bit
  // can't, as the age stays below the bound. These steps lead the tool from the
  // bound to an end of the wait.
  logic [W-1:0] age_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) age_q <= '0;
    else age_q <= age;
  end
  for (genvar i = 0; i < W; i++) begin : g_bit
    assert_rx_ends_inv_receive_end_turns: assert property (
        waits |-> s_eventually (!waits || age[i] != age_q[i])
    );
  end

  assert_rx_ends_inv_receive_end_over: assert property (waits |-> s_eventually !waits);

  cover_rx_ends_inv_receive_end_signs: cover property (waits && signs == $bits(signs)'(2));

  cover_rx_ends_inv_receive_end_stands: cover property (waits && stands == 3'd2);

endmodule

bind D2DAdapterView rx_ends_inv #(
  .QUIET(verif_cfg_pkg::RX_QUIET_CLOCKS)
) u_inv_rx_ends (
  .clk, .rst(dom_rst),
  .rx_open(u_fv.u_state.rx_open), .given(u_fv.u_state.start_given),
  .link_down(u_fv.u_state.link_down),
  .in_error(rdi_plStateSts == spec_fdi_pkg::STS_LINKERROR),
  .req(fdi_plRxActiveReq), .rdi_state(fdi_lpRxActiveSts),
  .closing(dut.linkManager.rxActive.closingReg),
  .alive(dut.d2dMainband.rxClockWatch.change),
  .quiet(dut.d2dMainband.rxClockWatch.quiet),
  .says_parked(dut.d2dMainband.rxClockWatch.parkedReg),
  .gate_parked(dut.d2dMainband.rxGate.parked),
  .gate_active(dut.d2dMainband.rxGate.active),
  .gate_echo(dut.d2dMainband.rxGate.echo),
  .wanted(dut.d2dMainband.io_state_rxWanted));
