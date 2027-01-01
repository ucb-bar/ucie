// The four-phase req/ack handshake that RDI and FDI use for wake and clock
// requests. The rules of the side under test are asserts, and those of the
// other side are assumes.

module req_ack_handshake_props #(
  parameter bit REQUESTER_IS_DUT = 1'b1,

  // Cycles between the request and the acknowledge of a side under test
  parameter int ACK_DELAY_CYCLES = 2,

  // Requester without clock gating may tie its request to 1. As the DUT it
  // then never drops the request, so rules that need a drop are omitted.
  parameter bit REQ_MAY_BE_TIED = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic req,
  input logic ack
);

  default clocking cb @(posedge clk); endclocking

  // Every signal is 0 out of reset, which the reset rules check. A reset may
  // arrive at any time, so the other rules skip the cycle after it.
  logic in_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) in_reset <= 1'b1;
    else in_reset <= 1'b0;
  end
  default disable iff (rst || in_reset);
  localparam bit REQ_NEVER_DROPS = REQUESTER_IS_DUT && REQ_MAY_BE_TIED;

  if (REQUESTER_IS_DUT) begin : g_dut_req
    if (REQ_NEVER_DROPS) begin : g_never_drops
      // Target checks its level out of reset
      assert_req_ack_tied_req_never_drops: assert property (req |=> req);
    end else begin : g_drops
      assert_req_ack_req_low_in_reset: assert property (disable iff (1'b0)
        in_reset && !rst |-> !req);

      // New request waits for the last acknowledge to fall
      assert_req_ack_req_rises_after_ack_falls: assert property (
          !req && ack |=> !req
      );

      assume_req_ack_ack_released_eventually: assume property (
          !req |-> s_eventually !ack
      );

      cover_req_ack_ack_one_cycle_after_req: cover property (
          $rose(req) ##1 $rose(ack)
      );
    end

    assume_req_ack_ack_low_in_reset: assume property (disable iff (1'b0)
      in_reset && !rst |-> !ack);

    // Full handshake, so the request stays high until it is acknowledged
    assert_req_ack_req_held_until_ack: assert property (req && !ack |=> req);

    // The other side may register the request once and return it, so the
    // acknowledge can arrive in the next cycle. This design waits one more
    // cycle.
    assume_req_ack_ack_rises_after_req: assume property (
        $rose(ack) |-> $past(req)
    );

    // Acknowledge drops only after the request has
    assume_req_ack_ack_held_while_req: assume property (ack && req |=> ack);

    // Every implementation answers, and releases once the request drops
    assume_req_ack_ack_eventually: assume property (req |-> s_eventually ack);
  end else begin : g_dut_resp
    // Request that is already high as reset ends is tied, and stays high
    logic req_is_tied;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) req_is_tied <= 1'b0;
      else if (in_reset) req_is_tied <= req;
    end
    if (REQ_MAY_BE_TIED) begin : g_tied
      assume_req_ack_tied_req_held: assume property (req_is_tied |-> req);

      cover_req_ack_tied_req_acked: cover property (req_is_tied && ack ##8 ack);
    end else begin : g_not_tied
      assume_req_ack_req_low_in_reset: assume property (disable iff (1'b0)
        in_reset && !rst |-> !req);
    end

    assert_req_ack_ack_low_in_reset: assert property (disable iff (1'b0)
      in_reset && !rst |-> !ack);

    assume_req_ack_req_held_until_ack: assume property (req && !ack |=> req);

    assume_req_ack_req_rises_after_ack_falls: assume property (
        !req && ack |=> !req
    );

    assert_req_ack_ack_rises_after_req: assert property (
        $rose(ack) |-> $past(req) && $past(req, ACK_DELAY_CYCLES)
    );

    assert_req_ack_ack_held_while_req: assert property (ack && req |=> ack);

    assert_req_ack_ack_eventually: assert property (req |-> s_eventually ack);

    assert_req_ack_ack_released_eventually: assert property (
        !req |-> s_eventually !ack
    );
  end

  // Complete handshake, and one that is held for some time after the
  // acknowledge
  cover_req_ack_req_and_ack_held: cover property (
      req && ack ##1 req && ack ##1 req && ack
  );
  if (!REQ_NEVER_DROPS) begin : g_round
    cover_req_ack_handshake: cover property ($fell(ack));

    // New request soon after the last acknowledge falls
    cover_req_ack_handshakes_back_to_back: cover property (
        $fell(ack) ##[1:2] req
    );
  end

endmodule

// Guarantees of a ReqAckRequester to its caller
module req_ack_requester_props #(
  parameter bit HAS_TIMEOUT = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic release_req,
  input logic done,
  input logic timed_out,

  // In cycles, where 0 means none. Software may change it at any time.
  input logic [23:0] timeout,
  input logic req,
  input logic ack
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Request rises only on a start, and drops only on a release
  assert_req_ack_requester_req_rises_after_start: assert property (
      $rose(req) |-> $past(start)
  );

  assert_req_ack_requester_req_falls_after_release: assert property (
      $fell(req) |-> $past(release_req || !start)
  );

  // done reports the acknowledged request, from the cycle after the acknowledge
  assert_req_ack_requester_done_after_ack: assert property (
      done == (req && $past(req && ack))
  );

  // Started request that is not released completes
  assert_req_ack_requester_done_eventually: assert property (
      start && !release_req |-> s_eventually (done || release_req || !start)
  );

  cover_req_ack_requester_done_after_ack: cover property (done);

  cover_req_ack_requester_req_released: cover property (
      $fell(req) && start && release_req
  );

  cover_req_ack_requester_req_withdrawn: cover property ($fell(req) && !start);

  if (HAS_TIMEOUT) begin : g_timeout
    // Consecutive whole cycles in which an edge of the other side has been
    // pending
    logic [23:0] edge_pending_cycles;
    always_ff @(posedge clk or posedge rst) begin
      if (rst || req == ack) edge_pending_cycles <= '0;
      else if (edge_pending_cycles != '1) begin
        edge_pending_cycles <= edge_pending_cycles + 24'd1;
      end
    end

    // Timeout is reported once the edge has been pending that long, never
    // earlier, and then for as long as it is pending. It never drops the
    // request, which assert_req_ack_requester_req_falls_after_release covers.
    assert_req_ack_requester_timeout_only_after_limit: assert property (
        timed_out |-> timeout != '0 && edge_pending_cycles >= timeout
    );

    assert_req_ack_requester_timeout_reported_at_limit: assert property (
        req != ack && timeout != '0 && edge_pending_cycles >= timeout |->
            timed_out
    );

    cover_req_ack_requester_no_timeout_when_disabled: cover property (
        timeout == '0 && edge_pending_cycles == 24'd8 && !timed_out
    );

    cover_req_ack_requester_timeout_waiting_for_ack: cover property (
        timed_out && req
    );

    cover_req_ack_requester_timeout_waiting_for_ack_release: cover property (
        timed_out && !req
    );
  end else begin : g_no_timeout
    assert_req_ack_requester_no_timeout_without_timer: assert property (
        !timed_out
    );
  end

endmodule

// Guarantees of a ReqAckResponder to its caller, whose clocks it requests
module req_ack_responder_props (
  input logic clk,
  input logic rst,
  input logic req,
  input logic ack,
  input logic ungate,
  input logic clocks_ok
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Acknowledge waits for the caller's clocks, which stay requested while
  // it is high and are released once the handshake is complete
  assert_req_ack_responder_ack_rises_with_clocks_running: assert property (
      $rose(ack) |-> $past(clocks_ok)
  );

  assert_req_ack_responder_ungate_held_during_ack: assert property (
      ack |-> ungate
  );

  assert_req_ack_responder_ungate_eventually: assert property (
      req |-> s_eventually ungate
  );

  assert_req_ack_responder_ungate_released_when_idle: assert property (
      !req && !ack && $past(!req && !ack) |-> !ungate
  );

  cover_req_ack_responder_ungate_released: cover property ($fell(ungate));

endmodule
