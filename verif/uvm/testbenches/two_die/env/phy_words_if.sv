// Records when the PHY takes a running clock and Track from the controller, and
// the first bit of each sideband packet. Bound into each die at the PHY's pins.
// The times are those of a PHY without any delay, which sends bit 0 of a word
// at the time it takes the word.
`timescale 1ps/100fs
interface phy_words_if
  import link_agent_pkg::*;
(
  input logic            div_clk,

  // Variables, so that an injected fault doesn't affect the design
  input var logic [31:0] clk_word,
  input var logic [31:0] track_word,
  input logic            sb_clk,
  input logic            sb_on
);
  localparam int      WORD_BITS    = 32;

  // Divided clock stops for a change of rate
  localparam realtime LONGEST_WORD = 10ns;

  typedef struct {
    logic    level;
    realtime run_start;
    realtime last_edge;
  } lane_t;

  lane_t   clk   = '{level: 1'b0, default: 0};
  lane_t   track = '{level: 1'b0, default: 0};
  realtime last_take;

  function automatic void take(ref lane_t lane, input logic [31:0] word,
                               input realtime ui);
    for (int i = 0; i < WORD_BITS; i++)
      if (word[i] === ~lane.level) begin
        realtime moment = $realtime + i * ui;
        lane.level = word[i];
        if (moment - lane.last_edge > LINK_REST) lane.run_start = moment;
        lane.last_edge = moment;
      end
  endfunction

  always @(posedge div_clk) begin
    if ($realtime - last_take < LONGEST_WORD) begin
      take(clk, clk_word, ($realtime - last_take) / WORD_BITS);
      take(track, track_word, ($realtime - last_take) / WORD_BITS);
    end
    last_take = $realtime;
  end

  // Two packets have at least two low bits between them
  localparam realtime SB_REST = 3ns;
  realtime sb_first;
  realtime sb_before;
  realtime sb_last;
  always @(posedge sb_clk) if (sb_on === 1'b1) begin
    if ($realtime - sb_last > SB_REST) begin
      sb_before = sb_first;
      sb_first  = $realtime;
    end
    sb_last = $realtime;
  end

  // Some simulators don't let a class read a member of a struct in an interface
  function automatic realtime clk_start();
    return clk.run_start;
  endfunction
  function automatic realtime clk_end();
    return clk.last_edge;
  endfunction
  function automatic realtime track_start();
    return track.run_start;
  endfunction
  function automatic realtime track_end();
    return track.last_edge;
  endfunction

  // Returns the time of the first bit, at the pins, of the packet that starts
  // on the wire at the given time
  function automatic realtime first_bit(realtime on_wire);
    return sb_first <= on_wire ? sb_first : sb_before;
  endfunction
endinterface

bind UcieTL phy_words_if u_phy_words (
  .div_clk    (phy.io_clkRst_txDivClk),
  .clk_word   (phy.io_tx_clkp),
  .track_word (phy.io_tx_track),
  .sb_clk     (phy.io_sb_txClk_clk),
  .sb_on      (phy.io_sb_txClk_d0)
);
