// Counts the words through the queue between the word clock and the chip clock,
// and records the first lost one. Bound into each die. The interface only
// observes, since the design's own assertion reports the loss.
`timescale 1ps/100fs
interface rx_queue_if (
  input logic word_clk,
  input logic word_rst,
  input logic enq_valid,
  input logic enq_ready,
  input logic chip_clk,
  input logic chip_rst,
  input logic deq_valid,
  input logic deq_ready
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  longint unsigned offered;
  longint unsigned lost;
  longint unsigned taken;
  longint unsigned first_lost;
  longint          deepest;
  realtime         t_first;
  realtime         t_last;
  realtime         t_lost;
  realtime         longest_pause;

  always @(posedge word_clk) begin
    if (!word_rst && enq_valid === 1'b1) begin
      if (offered == 0) t_first = $realtime;
      else if (lost == 0 && $realtime - t_last > longest_pause)
        longest_pause = $realtime - t_last;
      t_last = $realtime;
      offered++;
      if (enq_ready !== 1'b1) begin
        lost++;
        if (lost == 1) begin
          first_lost = offered;
          t_lost     = $realtime;
        end
      end else if (offered - lost - taken > deepest)
        deepest = offered - lost - taken;
    end
  end

  always @(posedge chip_clk)
    if (!chip_rst && deq_valid === 1'b1 && deq_ready === 1'b1) taken++;

  // Returns the words per microsecond, up to the first loss
  function automatic real rate();
    realtime t_end = lost > 0 ? t_lost : t_last;
    longint unsigned words = lost > 0 ? first_lost : offered;
    return t_end > t_first ? (words - 1) / ((t_end - t_first) / 1us) : 0;
  endfunction

  final begin
    string loss;
    loss = "none lost";
    if (lost > 0)
      loss = $sformatf("%0d lost, the first is word %0d", lost, first_lost);
    $display("[rx_queue_depth] %s", $sformatf(
      {"%m %0d words offered, %s, at most %0d waiting, %0.1f words a ",
       "microsecond, longest pause %0.1f ns"}, offered, loss, deepest, rate(),
      longest_pause / 1ns));
  end
endinterface

bind UcieTL rx_queue_if u_rx_queue (
  .word_clk  (rxAQ.rxClock),
  .word_rst  (rxAQ.rxReset),
  .enq_valid (rxAQ.in_valid),
  .enq_ready (rxAQ.queue.io_enq_ready),
  .chip_clk  (rxAQ.chipClock),
  .chip_rst  (rxAQ.chipReset),
  .deq_valid (rxAQ.out_valid),
  .deq_ready (rxAQ.out_ready)
);
