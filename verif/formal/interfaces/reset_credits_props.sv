// Every packet that the PHY has delivered gets its RDI credit back, also when
// RDI goes down afterwards. The Adapter is under test in d2d_adapter. The
// sideband channel of the PHY needs this, or credits would accumulate from Link
// to Link until the answers no longer fit into its queue.

module reset_credits_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,

  // "With a maximum of 32 credits"
  parameter int CREDITS = 32,

  // Cycles without a Link after which every older packet has its credit back.
  // It covers a packet that is still arriving, the PHY's answer to the wake and
  // then one credit per cycle for the backlog. So it holds only while the PHY
  // answers a wake within WAKE_ACK_MAX cycles.
  parameter int MAX_CYCLES_TO_RETURN = 16
) (
  input logic clk,
  input logic rst,

  // RDI is not in Active, PMNAK or Retrain, and there is no Link and no
  // training. It may be in LinkError, LinkReset or Disabled for all that time.
  // New requests of the remote begin with the training, and the registers may
  // keep one of them waiting.
  input logic no_link,

  // First phase of a packet that takes a credit, and of a register request
  input logic packet_starts,
  input logic request_starts,
  input logic credit_return,

  // Free input. Packets from before a cycle in which it is high count as old,
  // so what holds for it holds from every such cycle on.
  input logic restart_count
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int WIDTH = $clog2(CREDITS + 2);
  localparam int AGE_WIDTH = $clog2(MAX_CYCLES_TO_RETURN + 1);

  // Credit on the bus doesn't identify its packet, so it counts for the
  // oldest one
  logic [WIDTH-1:0] credits_pending, old_credits_pending;
  wire [WIDTH-1:0] credits_pending_next =
      credits_pending + WIDTH'(packet_starts) -
    WIDTH'(credit_return);
  logic [AGE_WIDTH-1:0] cycles_without_link;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {credits_pending, old_credits_pending, cycles_without_link} <= '0;
    end else begin
      credits_pending <= credits_pending_next;
      if (!no_link || restart_count) begin
        old_credits_pending <= credits_pending_next;
        cycles_without_link <= '0;
      end else begin
        old_credits_pending <= old_credits_pending - WIDTH'(credit_return &&
            old_credits_pending != '0);
        if (cycles_without_link != AGE_WIDTH'(MAX_CYCLES_TO_RETURN)) begin
          cycles_without_link <= cycles_without_link + 1'b1;
        end
      end
    end
  end

  property p_pending_within_limit;
    credits_pending <= WIDTH'(CREDITS);
  endproperty
  property p_returned_within_limit_without_link;
    no_link && cycles_without_link == AGE_WIDTH'(MAX_CYCLES_TO_RETURN) |->
        old_credits_pending == '0;
  endproperty
  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_reset_credits_pending_within_limit: assert property (
        p_pending_within_limit
    );

    assert_reset_credits_returned_within_limit_without_link: assert property (
        p_returned_within_limit_without_link
    );
  end else begin : g_channel
    assume_reset_credits_pending_within_limit: assume property (
        p_pending_within_limit
    );

    assume_reset_credits_returned_within_limit_without_link: assume property (
        p_returned_within_limit_without_link
    );
  end

  // Request is the only packet without its credit as the Link goes down, and
  // then its credit arrives while there is no Link
  logic is_request, link_down_with_pending_request;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {is_request, link_down_with_pending_request} <= '0;
    end else begin
      if (packet_starts) is_request <= request_starts;
      link_down_with_pending_request <= no_link &&
          (link_down_with_pending_request ||
          cycles_without_link == '0 && old_credits_pending == WIDTH'(1) &&
        is_request) && !packet_starts;
    end
  end

  cover_reset_credits_pending_at_link_down: cover property (
      !no_link && credits_pending == WIDTH'(1) && is_request ##1 no_link
  );

  cover_reset_credits_returned_without_link: cover property (
      link_down_with_pending_request && credit_return
  );

endmodule
