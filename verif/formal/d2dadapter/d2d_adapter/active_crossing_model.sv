// Models whether one die may be in Active, based on the messages between the
// two dies. It needs a request from the other die and a response to its own.

module active_crossing_model #(
  // Whether a response of the other die still counts if it arrives in the same
  // clock in which both agree to leave the Link
  parameter bit SAME_CLOCK_COUNTS = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic link_down,

  // From this die, and from the other die once the last word is sent
  input logic asks,
  input logic request,
  input logic response,

  // Request for LinkReset or Disabled was answered
  input logic down_agreed,

  // Agreement and the response fall into one clock, and the response counts
  output logic both_at_once,

  // Messages up to this clock no longer count
  output logic starts_over,
  output logic may_be_active
);

  logic asked, request_there, response_there;
  assign may_be_active = request_there && response_there;
  assign both_at_once = SAME_CLOCK_COUNTS && !link_down && down_agreed &&
    !may_be_active && response && asked && request_there;

  // Link ends without having been in Active, so earlier messages no longer
  // count. A die that may have been Active can still have words in flight.
  assign starts_over = link_down ||
    down_agreed && !may_be_active && !both_at_once;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      asked <= 1'b0;
      request_there <= 1'b0;
      response_there <= 1'b0;
    end else begin
      asked <= asks || asked && !starts_over;
      request_there <= request || request_there && !starts_over;
      response_there <= response && asked && !starts_over ||
        response_there && !starts_over;
    end
  end

endmodule
