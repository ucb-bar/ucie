// Proof helper for the credits that the Protocol Layer gets back on FDI. A
// request owes one credit while it is behind the port, in its queue, or among
// those that are returned at one per clock.

module layer_credits_inv #(
  parameter int SLOTS = 32,
  localparam int COUNT_WIDTH = $clog2(SLOTS) + 1
) (
  input logic clk,
  input logic rst,

  // Requests on FDI that have ended and whose credit wasn't returned yet
  input logic [COUNT_WIDTH-1:0] owed,

  // Request has just ended, good or not
  input logic arrived,
  input logic [COUNT_WIDTH-1:0] queued,
  input logic [COUNT_WIDTH-1:0] pending
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  typedef logic [COUNT_WIDTH+1:0] total_t;
  always_comb begin
    if (!rst) begin

      assert_layer_credits_inv_credits_kept: assert (total_t'(owed) ==
        total_t'(arrived) + queued + pending);
  end
  end

  cover_layer_credits_inv_credits_wait: cover property (
      arrived && queued != '0 && pending != '0
  );

endmodule
