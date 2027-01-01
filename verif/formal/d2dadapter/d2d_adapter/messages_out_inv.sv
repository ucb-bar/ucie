// Proof helpers for the path of a message to the Adapter of the remote. While a
// message is due it waits with its sender, in the queue or in the serializer,
// and it leaves each of these places. The rules about answers follow from these
// steps.
module messages_out_inv
  import link_message_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic rdi_up,
  input logic inband_pres,

  // Config port of RDI may send, and the reasons why it can't
  input logic moves,
  input logic no_credit,
  input logic awake,
  input logic wake_req,

  // Credit count of the sender, which is ahead of the port
  input logic [5:0] credits,
  input logic [5:0] pin_credits,
  input logic message_starts,
  input logic [KINDS-1:0] not_out,
  input logic buffer_full,

  // Link state machines offer a message
  input logic offers,
  input logic [KINDS-1:0] offered,
  input logic takes,
  input logic [KINDS-1:0] owes,
  input logic [KINDS-1:0] started,
  input logic [KINDS-1:0] dropped,

  // Refusal of a power state
  input logic power_owed,
  input logic clears_pending,
  input logic fdi_active,
  input logic link_down,
  input logic [2:1] power_asked,
  input logic power_pending,
  input logic power_due,
  input logic [4:0] power_floor,
  input logic power_waits,
  input logic power_leaves,
  input logic power_flag,
  input logic parity_comes
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  /////////////////////////
  // Common message path //
  /////////////////////////
  assert_messages_out_inv_credit: assert property (
      no_credit && rdi_up |-> s_eventually (!no_credit || !rdi_up)
  );

  assert_messages_out_inv_awake: assert property (
      rdi_up |-> s_eventually (awake || !rdi_up)
  );

  assert_messages_out_inv_awake_stays: assert property (awake |=> awake);

  assert_messages_out_inv_moves: assert property (
      rdi_up |-> s_eventually (moves || !rdi_up)
  );
  for (genvar k = 0; k < KINDS; k++) begin : g_kind
    assert_messages_out_inv_starts: assert property (
        owes[k] && inband_pres && rdi_up |-> s_eventually (
          started[k] || dropped[k] || !inband_pres || !rdi_up)
    );
  end
  logic [5:0] credits_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) credits_q <= '0;
    else credits_q <= credits;
  end

  // Without a new message the number inside doesn't grow, and each start lowers
  // it
  logic [3:0] ahead, ahead_q;
  logic takes_q, starts_q;
  assign ahead = 4'($countones(not_out));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {ahead_q, takes_q, starts_q} <= '0;
    else {ahead_q, takes_q, starts_q} <= {ahead, takes, message_starts};
  end

  assert_messages_out_inv_no_more: assert property (##1 !takes_q |-> ahead <= ahead_q);

  assert_messages_out_inv_message_leaves: assert property (
      ##1 starts_q && !takes_q |-> ahead < ahead_q
  );

  // Buffer before the queues is full only while the completions for FDI
  // fill their queue, which has space again as soon as one has left
  localparam int FULL_MOST = 6;
  logic [2:0] full_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) full_for <= '0;
    else full_for <= !buffer_full ? '0 : full_for + 3'(full_for != '1);
  end

  assert_messages_out_inv_buffer: assert property (
      buffer_full |-> full_for < 3'(FULL_MOST)
  );

  assert_messages_out_inv_takes: assert property (
      offers && !buffer_full && credits != '0 |-> takes
  );

  // Count of the sender is at most one ahead of the pins, and it uses one
  // credit per cycle
  assert_messages_out_inv_count_near: assert property (credits + 6'd1 >= pin_credits);

  assert_messages_out_inv_count_falls: assert property (##1 credits + 6'd1 >= credits_q);

  assert_messages_out_inv_taken: assert property (
      offers && rdi_up |-> s_eventually (takes || !offers || !rdi_up)
  );

  logic [2:1] parity_asked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) parity_asked <= '0;
    else parity_asked <= {parity_asked[1], parity_comes};
  end

  /////////////////////////
  // Power state refusal //
  /////////////////////////
  localparam int REFUSAL = 11;
  wire power_there = power_asked != '0 || power_pending || power_waits ||
    power_leaves;

  // Active on both sides for a few clocks, so nothing of an earlier end remains
  // in the delay lines of the link manager
  localparam logic [2:0] SETTLED = 3'd7;
  wire steady_now = fdi_active && rdi_up && inband_pres && !link_down;
  logic [2:0] steady_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) steady_for <= '0;
    else steady_for <= !steady_now ? '0 : steady_for + 3'(steady_for != '1);
  end
  wire steady = steady_now && steady_for == SETTLED;

  assert_messages_out_inv_not_cleared: assert property (steady |-> !clears_pending);

  // Refusal is in one place after the other until it is sent
  assert_messages_out_inv_power_one: assert property (
      steady |-> $countones({power_asked, power_pending, power_waits,
        power_leaves}) <= 1
  );

  assert_messages_out_inv_power_comes: assert property (
      steady && power_asked[1] |=> power_there || !power_owed || !steady
  );

  assert_messages_out_inv_power_lands: assert property (
      steady && power_asked[2] |=>
        power_pending || power_waits || power_leaves || !power_owed || !steady
  );

  assert_messages_out_inv_power_taken: assert property (
      steady && power_pending |=> power_pending || power_waits
  );

  assert_messages_out_inv_power_handed: assert property (
      steady && takes && offered[REFUSAL] |=> !power_pending || !steady
  );

  assert_messages_out_inv_power_waits: assert property (
      steady && power_waits |=> power_waits || power_leaves || !steady
  );

  assert_messages_out_inv_power_leaves: assert property (
      steady && power_leaves && power_owed |=>
        power_leaves || !power_owed || !steady
  );

  assert_messages_out_inv_power_kept: assert property (
      steady && power_there && power_owed |=>
        power_there || !power_owed || !steady
  );

  // It is offered once its minimum time of 1 us has passed
  logic [5:0] power_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      power_for <= '0;
    end else begin
      power_for <= !power_pending || !steady_now || power_due ? '0 :
        power_for + 6'(power_for != '1);
    end
  end

  assert_messages_out_inv_power_floor: assert property (
      steady_for != '0 && power_pending && !power_due |->
        7'(power_for) + 7'(power_floor) <= 7'd20
  );

  assert_messages_out_inv_power_stays_due: assert property (
      steady && power_pending && power_due |=>
        power_due || !power_pending || !steady
  );

  // Flag of the sender for the last refusal stays a few clocks longer than
  // that refusal, but not as long as the minimum time
  assert_messages_out_inv_power_mark: assert property (
      steady_for != '0 && power_pending && power_flag |->
        !power_due && power_floor >= 5'd10
  );

  assert_messages_out_inv_power_offered: assert property (
      steady && power_pending && power_due |-> offered[REFUSAL]
  );

  // From the queue to its last word
  assert_messages_out_inv_power_pending: assert property (
      steady && power_waits |-> owes[REFUSAL]
  );

  assert_messages_out_inv_power_starts: assert property (
      steady && started[REFUSAL] && power_owed |=>
        power_leaves || !power_owed || !steady
  );

  assert_messages_out_inv_power_not_dropped: assert property (steady |-> !dropped[REFUSAL]);
  logic [2:0] leaves_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      leaves_for <= '0;
    end else begin
      leaves_for <= !power_leaves ? '0 :
        leaves_for + 3'(moves && leaves_for != '1);
    end
  end

  assert_messages_out_inv_power_out: assert property (power_leaves |-> leaves_for <= 3'd4);

  // Refusal that is due in Active is always in one of its places, whatever
  // happened before
  assert_messages_out_inv_power_there: assert property (
      steady && power_owed |-> power_there
  );

  cover_messages_out_inv_power_offered: cover property (
      steady && power_owed && offered[REFUSAL]
  );

  cover_messages_out_inv_power_leaves: cover property (
      steady && power_owed && power_leaves
  );

endmodule
