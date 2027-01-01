// Input of a synchronizer one and two edges ago, for the helpers that
// follow a word through one. The flow has such copies in its model of a late
// synchronizer, but a coverage run omits that model.

module sync_past_inv #(
  // Reset value of the synchronizer
  parameter bit INIT = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic d
);

  logic d_q, d_q2;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      d_q <= INIT;
      d_q2 <= INIT;
    end else begin
      d_q <= d;
      d_q2 <= d_q;
    end
  end

endmodule

bind AsyncResetSynchronizerPrimitiveShiftReg_d3_i0 sync_past_inv u_past_sync_2 (
  .clk(clock), .rst(reset), .d(io_d_0));
bind SidebandLinkDeserializer sync_past_inv u_past_flushObservedSync_REG (
  .clk(clock), .rst(reset), .d(flushObserved));
bind SidebandLinkDeserializer sync_past_inv u_past_epochSync_REG (
  .clk(negFwClock), .rst(reset), .d(regAccessEpoch));
bind SidebandLinkDeserializer sync_past_inv u_past_flushSync_REG (
  .clk(negFwClock), .rst(reset), .d(flushPending));
bind SidebandLinkDeserializer sync_past_inv u_past_headerCpErrSync_REG (
  .clk(clock), .rst(reset), .d(headerCpErrToggle));
bind SidebandLinkDeserializer sync_past_inv #(.INIT(1'b1))
  u_past_idleStatusSync_REG (.clk(clock), .rst(reset), .d(idleStatus));
