// Handshake rules, bound into each Adapter and each Physical Layer, once for
// each request and acknowledge pair on RDI and FDI. The two signals always
// change alternately, so that a clock gated side can wake up first.
module handshake_rules #(
  parameter string NAME = ""
) (
  input logic clock,
  input logic reset,
  input logic req,
  input logic ack,

  // Sideband data that may only be sent once the other side is awake
  input logic cfg_valid
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Spec requires an answer without a time limit, so this is a watchdog of
  // the testbench. Both sides run on this clock and answer behind a
  // synchronizer of two flops, so the limit is eight times that delay.
  localparam int unsigned ANSWER_CLOCKS = 16;

  logic        was_req = 1'b0;
  logic        was_ack = 1'b0;
  realtime     asked_at;
  realtime     slowest;
  realtime     first_at;
  int unsigned answers;
  int unsigned parts;
  int unsigned waited;

  always @(posedge clock) begin
    if (reset !== 1'b0) begin
      was_req <= 1'b0;
      was_ack <= 1'b0;
      waited  <= 0;
    end else begin
      was_req <= req === 1'b1;
      was_ack <= ack === 1'b1;
      if (req === 1'b1 && !was_req) asked_at = $realtime;
      if (ack === 1'b1 && !was_ack) begin
        answers++;
        if (answers == 1) first_at = $realtime;
        if ($realtime - asked_at > slowest) slowest = $realtime - asked_at;
        if (!was_req)
          `uvm_error("wake_ack_early", $sformatf(
            "expected the acknowledge of %s after the request, not with it",
            NAME))
      end
      if (ack !== 1'b1 && was_ack && was_req)
        `uvm_error("wake_ack_drops", $sformatf(
          "expected the acknowledge of %s to stay as long as the request",
          NAME))
      if (req !== 1'b1 && was_req && !was_ack)
        `uvm_error("wake_req_drops", $sformatf(
          "expected %s to stay up until its acknowledge", NAME))
      waited <= req === 1'b1 && ack !== 1'b1 ? waited + 1 : 0;
      if (waited == ANSWER_CLOCKS)
        `uvm_error("wake_no_ack", $sformatf(
          {"expected an acknowledge of %s within %0d clocks, a limit of the ",
           "testbench and not of the spec"}, NAME, ANSWER_CLOCKS))
      if (cfg_valid === 1'b1) begin
        parts++;
        if ((req & ack) !== 1'b1)
          `uvm_error("wake_cfg", $sformatf(
            "expected sideband data after %s only while both are high, actual %b",
            NAME, {req, ack}))
      end
    end
  end

  final
    $display("[clock_wake_answers] %s", $sformatf(
      {"%m sampled %0d answers, the first at %0.3f us, %0.1f ns at most, and %0d ",
       "parts of packets"}, answers, first_at / 1us, slowest / 1ns, parts));
endmodule

bind LogicalPhy handshake_rules #(.NAME("lp_wake_req on RDI")) u_wake (
  .clock     (clock),
  .reset     (reset),
  .req       (io_rdi_lpWakeReq),
  .ack       (io_rdi_plWakeAck),
  .cfg_valid (io_rdi_lpCfgVld)
);

bind LogicalPhy handshake_rules #(.NAME("pl_clk_req on RDI")) u_clk (
  .clock     (clock),
  .reset     (reset),
  .req       (io_rdi_plClkReq),
  .ack       (io_rdi_lpClkAck),
  .cfg_valid (io_rdi_plCfgVld)
);

bind D2DAdapter handshake_rules #(.NAME("lp_wake_req on FDI")) u_wake (
  .clock     (clock),
  .reset     (reset),
  .req       (io_fdi_lpWakeReq),
  .ack       (io_fdi_plWakeAck),
  .cfg_valid (io_fdi_lpCfgVld)
);

bind D2DAdapter handshake_rules #(.NAME("pl_clk_req on FDI")) u_clk (
  .clock     (clock),
  .reset     (reset),
  .req       (io_fdi_plClkReq),
  .ack       (io_fdi_lpClkAck),
  .cfg_valid (io_fdi_plCfgVld)
);
