// The pattern reader's handshake as its starter sees it. pattern_reader asserts
// it and the reader crossing assumes it. When results may change is stated
// separately on each side, since the crossing must also allow for a late lane
// map change.

module PatternReaderEngine_props #(
  parameter bit ENGINE_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  input logic resp_ready,
  input logic req_ready,
  input logic resp_valid,
  input logic verdict_final
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // A start opens a window, even over one already open. done turns it into a
  // waiting verdict, and a read clears that.
  logic win, res;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      win <= 1'b0;
      res <= 1'b0;
    end else if (start) begin
      win <= 1'b1;
      res <= 1'b0;
    end else if (win && done) begin
      win <= 1'b0;
      res <= 1'b1;
    end else if (res && resp_ready) begin
      res <= 1'b0;
    end

  // Ready means no window open and no verdict waiting
  property p_ready;
    req_ready == (!win && !res);
  endproperty
  // The verdict is valid from done until it is read
  property p_resp_valid;
    resp_valid == res;
  endproperty
  // verdict_final is high whenever no window is open
  property p_final;
    verdict_final == !win;
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_pre_ready: assert property (p_ready);
    assert_pre_resp_valid: assert property (p_resp_valid);
    assert_pre_final: assert property (p_final);
  end else begin : g_user
    assume_pre_ready: assume property (p_ready);
    assume_pre_resp_valid: assume property (p_resp_valid);
    assume_pre_final: assume property (p_final);
  end

endmodule
