// RDI credit of a register request is returned before its completion is
// sent. The remote may send its next request after the completion arrives, and
// the PHY needs a credit to accept it. The Adapter is under test in
// d2d_adapter, and the logic that waits for the credit is in
// logphy_sideband_channel.

module answer_credit_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,
  parameter int CREDITS = 32
) (
  input logic clk,
  input logic rst,

  // New Link starts. Requests of an older Link aren't answered after that.
  input logic link_starts,

  // First phase on pl_cfg of a packet that is neither a message nor a
  // completion
  input logic request_starts,
  input logic credit_return,

  // Returned credit belongs to a message, not to a request. It is the same
  // net as in message_credit_props. The bus doesn't identify the owner, so the
  // Adapter checker picks one assignment and proves all rules with it. The net
  // is free where the Adapter isn't under test, so proofs there hold for every
  // consistent assignment. Each credit counts once, so a surplus or missing
  // credit still fails.
  input logic credit_for_message,

  // First phase of a completion on lp_cfg, and the last if it is no Stall
  input logic completion_starts,
  input logic request_completed
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Requests still waiting for their credit, and requests still waiting for
  // their completion. A dropped request stays in the second count until the
  // next Link. At a new Link that count restarts from the requests without a
  // credit, as they may belong to either Link.
  localparam int WIDTH = $clog2(CREDITS + 2);
  logic [WIDTH-1:0] credits_pending, completions_pending;
  wire request_credit_returned = credit_return && !credit_for_message;
  wire [WIDTH-1:0] credits_pending_now =
      credits_pending - WIDTH'(request_credit_returned);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {credits_pending, completions_pending} <= '0;
    end else begin
      credits_pending <= credits_pending_now + WIDTH'(request_starts);
      if (link_starts) begin
        completions_pending <= credits_pending_now + WIDTH'(request_starts);
      end else if (request_starts != request_completed && (request_starts ?
               completions_pending != '1 : completions_pending != '0)) begin
        completions_pending <= request_starts ?
            completions_pending + 1'b1 : completions_pending - 1'b1;
      end
    end
  end

  // So all requests without their credit are among the open requests other than
  // the one being answered. The same applies to a Stall, as the request has
  // left the buffer by then. That request stays open, and its credit is not
  // returned a second time. This Adapter sends no Stall, so no cover requires
  // one.
  property p_returned_before_completion;
    completion_starts |-> credits_pending_now < completions_pending;
  endproperty
  property p_only_for_pending_request;
    request_credit_returned |-> credits_pending != '0;
  endproperty

  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_completion_credit_returned_before_completion: assert property (
        p_returned_before_completion
    );

    assert_completion_credit_only_for_pending_request: assert property (
        p_only_for_pending_request
    );
  end else begin : g_channel
    assume_completion_credit_returned_before_completion: assume property (
        p_returned_before_completion
    );

    assume_completion_credit_only_for_pending_request: assume property (
        p_only_for_pending_request
    );
  end

  cover_completion_credit_returned_one_cycle_before_completion: cover property (
      request_credit_returned && completions_pending == WIDTH'(1)
          ##1 completion_starts
  );

  cover_completion_credit_completion_with_two_pending: cover property (
      completion_starts && completions_pending == WIDTH'(2) &&
          credits_pending_now == '0
  );

  // Two requests are open and one still waits for its credit
  cover_completion_credit_completion_with_other_credit_pending: cover property (
      completion_starts && completions_pending == WIDTH'(2) &&
          credits_pending_now == WIDTH'(1)
  );

endmodule
