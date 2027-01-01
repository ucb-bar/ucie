// Register request of the other die ends with its Link. The Adapter is under
// test in d2d_adapter. The PHY's sideband channel needs the port free of old
// answers when a new Link trains.

module old_requests_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,

  // Cycles with no Link and no training after which no answer starts. The
  // Adapter drops waiting answers immediately, and one that wins the port in
  // the cycle of the drop appears after two flops.
  parameter int DROP_CYCLES = 4
) (
  input logic clk,
  input logic rst,

  // pl_inband_pres or pl_phyinrecenter is high
  input logic link_there,

  // Last phase of a request of the other die on pl_cfg, and the first one
  // of a completion on lp_cfg
  input logic request_comes,
  input logic completion_starts
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int LOW_WIDTH = $clog2(DROP_CYCLES + 1);
  logic [LOW_WIDTH-1:0] low_for;
  wire long_gone = low_for == LOW_WIDTH'(DROP_CYCLES);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) low_for <= LOW_WIDTH'(DROP_CYCLES);
    else if (link_there) low_for <= '0;
    else if (!long_gone) low_for <= low_for + 1'b1;
  end

  // Set by a request since then, which has no answer yet. A Stall is also an
  // answer, so this only shows whether there has been a request at all.
  logic asked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      asked <= 1'b0;
    end else begin
      asked <= link_there && request_comes || asked &&
        !(long_gone && !link_there);
    end
  end

  property p_old_answers_end;
    !link_there && long_gone |-> !completion_starts;
  endproperty

  // Nothing waiting at the end of a Link appears on the next Link either
  property p_only_new_answers; completion_starts |-> asked; endproperty
  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_old_requests_answers_end: assert property (p_old_answers_end);

    assert_old_requests_only_new: assert property (p_only_new_answers);
  end else begin : g_channel
    assume_old_requests_answers_end: assume property (p_old_answers_end);

    assume_old_requests_only_new: assume property (p_only_new_answers);
  end

  cover_old_requests_answer_late: cover property (
      !link_there && low_for != '0 && completion_starts
  );

  cover_old_requests_next_link: cover property (
      asked && !link_there ##[1:$] !asked ##[1:$] completion_starts
  );

endmodule
