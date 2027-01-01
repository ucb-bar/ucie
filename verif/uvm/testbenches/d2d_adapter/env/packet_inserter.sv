// Inserts one more packet on RDI's config bus towards the design. A packet of
// the PHY that begins in the meantime follows it, complete and in order. With
// only_delays the bus is idle for the same clocks
module packet_inserter
  import uvm_pkg::*;
#(
  parameter int unsigned WIDTH = 32
) (
  input logic clock,
  input logic reset,
  input logic is_wanted,
  input logic only_delays,
  input logic [63:0] header,
  input logic sent_valid,
  input logic [WIDTH-1:0] sent_word,
  output logic is_taken,
  output logic heard_valid,
  output logic [WIDTH-1:0] heard_word,

  // Words of the PHY that the design hasn't received yet, and words that were
  // delayed
  output int unsigned words_left,
  output int unsigned words_late
);
  `include "uvm_macros.svh"

  localparam int unsigned QUIET_CLOCKS = 8;
  localparam int unsigned HEADER_WORDS = 64 / WIDTH;
  int unsigned quiet_clocks;

  // Words that the design hasn't received yet, with the next one in place 0.
  // One leaves in every clock and at most one arrives, so there is always room
  logic [WIDTH-1:0] waiting[HEADER_WORDS];
  logic [HEADER_WORDS-1:0] is_waiting;
  logic [HEADER_WORDS-1:0] is_ours;

  // Words that the PHY has sent and the design hasn't received yet. `follows`
  // is set for a word that came directly after the one before
  typedef struct {
    logic [WIDTH-1:0] word;
    bit follows;
  } sent_word_s;
  sent_word_s unheard[$];
  sent_word_s first;
  bit was_sent, was_heard;

  // Always initialized, as the simulator starts these with random values
  initial begin
    quiet_clocks = 0;
    is_waiting = 0;
    is_ours = 0;
    was_sent = 0;
    was_heard = 0;
    words_left = 0;
    words_late = 0;
  end

  assign is_taken = is_wanted && !reset && is_waiting == 0 &&
                    quiet_clocks == QUIET_CLOCKS && sent_valid === 0;
  assign heard_valid = is_waiting[0] ? !(is_ours[0] && only_delays)
                                     : sent_valid;
  assign heard_word = is_waiting[0] ? waiting[0] : sent_word;

  always @(posedge clock) begin
    if (reset || sent_valid !== 0) quiet_clocks <= 0;
    else if (quiet_clocks < QUIET_CLOCKS) quiet_clocks <= quiet_clocks + 1;
    if (reset) is_waiting <= 0;
    else if (is_taken) begin
      foreach (waiting[i]) waiting[i] <= header[i*WIDTH+:WIDTH];
      is_waiting <= '1;
      is_ours <= '1;
    end else begin
      // All words move up, and a new word takes the last place that was in use
      foreach (waiting[i]) begin
        if (is_waiting[i] && !(is_waiting >> (i + 1) & 1'b1)) begin
          waiting[i] <= sent_word;
          is_waiting[i] <= sent_valid === 1;
        end else begin
          waiting[i] <= waiting[(i + 1) % HEADER_WORDS];
          is_waiting[i] <= 1'(is_waiting >> (i + 1));
        end
        is_ours[i] <= 1'(is_ours >> (i + 1));
      end
    end
  end

  // Every word of the PHY has to reach the design
  wire hears_sent = heard_valid === 1 && !(is_waiting[0] && is_ours[0]);

  always @(posedge clock) begin
    if (reset) begin
      unheard.delete();
      was_sent = 0;
      was_heard = 0;
    end else begin
      if (sent_valid === 1) unheard.push_back('{sent_word, was_sent});
      if (hears_sent) begin
        first = '{'x, 0};
        if (unheard.size() != 0) first = unheard.pop_front();
        if (first.word !== heard_word || first.follows && !was_heard)
          `uvm_error("packet_inserter", $sformatf(
              "expected 0x%0h, %s the word before it, actual 0x%0h", first.word,
              first.follows ? "right behind" : "after", heard_word))
        if (is_waiting[0]) words_late++;
      end
      was_sent = sent_valid === 1;
      was_heard = hears_sent;
    end
    words_left = unheard.size();
  end
endmodule
