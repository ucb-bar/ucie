// Checks whether the ideal PHY has delivered every UI of a pattern when the
// gated clock stops. The spec provides 16 UI of clock after the last group for
// this. UI that a model holds back are missing in one test and appear in the
// next one, which can be mistaken for a fault of the controller. Such a run
// reports that the model is wrong, and doesn't count.
//
// Run without early words has a PHY like the design's, which needs a longer
// postamble from software than that of the spec. Until software has set this,
// such a PHY holds UI back, and the run only counts these cases.
`timescale 1ps/100fs
module last_word_watch
  import ideal_phy_pkg::*;
(
  // Signals of the receiver:
  // - a change for each sample
  // - the number of UI that it still holds
  // - whether it uses the remote's clock
  input realtime last_sample,
  input realtime sample_gap,
  input int      held_ui,

  // Set if the model delivers words that aren't full
  input logic    early_words,
  input logic    on_link_clk
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  localparam int POSTAMBLE_UI = 16;

  // Clock counts as idle once this many UI had no edge
  localparam int REST_UI      = 8;

  // Longer than a UI at the lowest rate
  localparam realtime LONGEST_UI = 1ns;

  // Valid as the remote sent it, without the errors that a test injects
  logic sent_valid;
  bit   of_die_a;

  // Number of clock UI since the last group ended
  int          behind;
  realtime     ui = LONGEST_UI;
  bit          armed;
  int unsigned judged;
  int unsigned kept;

  initial of_die_a = uvm_is_match("*dut_a*", $sformatf("%m"));
  assign sent_valid = of_die_a ? tb.b_link.sent_valid
                               : tb.a_link.sent_valid;

  // Receiver restarts with each reset and each change of its clock
  always @(on_link_clk) armed = 0;

  always @(last_sample) if (on_link_clk === 1'b1) begin
    if (sample_gap < LONGEST_UI) ui = sample_gap;
    if (sent_valid === 1'b1) begin
      behind = -VALID_LOW_UI;
      armed  = 1;
    end else begin
      behind++;
    end
  end

  always begin
    realtime seen;
    @(last_sample);
    do begin
      seen = last_sample;
      #(REST_UI * ui);
    end while (last_sample != seen);
    `uvm_info("last_word", $sformatf(
      "%m the clock stopped %0d UI after Valid, %0d UI held, checked %b",
      behind, held_ui, armed), UVM_HIGH)
    if (armed && on_link_clk === 1'b1 && behind >= POSTAMBLE_UI) judge();
    armed = 0;
  end

  function automatic void judge();
    judged++;
    if (held_ui <= behind) return;
    kept++;
    if (!early_words) return;
    `uvm_error("model_kept_ui", $sformatf(
      "%m expected the whole pattern handed over %0d UI after it, %0d UI left",
      behind, held_ui - behind))
  endfunction

  final $display("[last_words_before_down] %s", $sformatf(
    "%m checked %0d stops of the clock, %0d of them with UI left", judged, kept));
endmodule

bind ideal_receiver last_word_watch u_last_word (
  .last_sample (last_sample),
  .sample_gap  (sample_gap),
  .held_ui     (count),
  .early_words (least_ui < WORD_UI),
  .on_link_clk (use_own_clk === 1'b0 && divider_rstb === 1'b1)
);
