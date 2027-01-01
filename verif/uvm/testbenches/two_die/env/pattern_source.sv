// Sends a training pattern in place of the die's pattern, so that the other die
// receives patterns that the design never sends. The pattern, its bursts and
// the gated clock follow only the spec. The die's own pattern has to last
// longer, since its clock edges provide the timing. While the die is silent,
// the timing is taken from its running clock. If the clock of the die is
// parked, the pattern provides its own clock.
`timescale 1ps/100fs
module pattern_source
  import link_agent_pkg::*;
(
  link_if.channel                   link,
  output wire [LINK_DATA_LANES-1:0] data,
  output wire                       valid,
  output wire                       clk_p,
  output wire                       clk_n
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  localparam int GROUP_UI = 8;
  localparam int VALID_UI = 4;

  // Clock is parked once it had no edge for this long
  localparam int PARKED_UI = 10;
  localparam int QUIET_UI  = 16;

  logic                       owns  = 1'b0;
  logic [LINK_DATA_LANES-1:0] bits  = '0;
  logic                       frame = 1'b0;

  // Level of the clock pair while the gate is shut
  logic gate  = 1'b1;
  logic level = 1'b0;

  assign data  = owns ? bits  : link.tx_data;
  assign valid = owns ? frame : link.tx_valid;
  assign clk_p = gate ? link.tx_clk_p : level;
  assign clk_n = gate ? link.tx_clk_n : ~level;

  realtime last_clk;
  realtime last_valid;
  always @(link.tx_clk_p) last_clk = $realtime;
  always @(link.tx_valid) last_valid = $realtime;

  // Pattern for the remote, and the pattern that the die itself has to send
  training_pattern wanted;
  training_pattern own;

  // Parked clock of a silent die is replaced by one edge in each UI
  logic makes_clock = 1'b0;
  wire  clk_edges   = makes_clock ? level : link.tx_clk_p;
  always @(posedge makes_clock)
    while (makes_clock) begin
      #(link.pattern.ui);
      if (makes_clock) level = ~level;
    end

  // Number of parks between the bursts of one pattern, by level
  int parks [2];

  always @(link.patterns_asked)
    if (link.patterns_asked != link.patterns_sent) begin
      frame = 1'b0;
      bits  = link.tx_data;
      owns  = 1'b1;
      if (link.pattern.alone) begin
        if ($realtime - last_clk > PARKED_UI * link.pattern.ui) begin
          level       = 1'b0;
          gate        = 1'b0;
          makes_clock = 1'b1;
        end
        @(clk_edges);
        #(link.pattern.ui / 2);
      end else begin
        @(posedge link.tx_valid);
      end
      send(link.pattern);
      makes_clock = 1'b0;

      // Die's own pattern has ended by then, with its clock low
      while ($realtime - last_valid < QUIET_UI * link.pattern.ui ||
             (link.pattern.gated &&
              $realtime - last_clk < PARKED_UI * link.pattern.ui))
        #(link.pattern.ui);
      gate = 1'b1;
      owns = 1'b0;
      link.patterns_sent++;
    end

  task automatic send(link_pattern_t pattern_to_send);
    realtime start  = $realtime;
    int      burst  = pattern_to_send.request.burst;
    int      period = burst + pattern_to_send.request.idle;
    int      length = period * pattern_to_send.request.iterations;
    int      wrong  = 0;
    realtime to_data;
    parks  = '{0, 0};
    wanted = new(pattern_to_send.request.data_pattern);
    own    = new(PATTERN_LFSR);
    put(pattern_to_send, 0, length);
    for (int ui = 0; ui < length + pattern_to_send.postamble + 1; ui++) begin
      @(clk_edges);
      if (ui == 0) to_data = pattern_to_send.ui - ($realtime - start);
      if (pattern_to_send.gated) move_gate(pattern_to_send, ui);
      if (!pattern_to_send.alone) wrong += |((link.tx_data ^ own.next()) & pattern_to_send.lanes);
      #(to_data);
      put(pattern_to_send, ui + 1, length);
    end
    if (pattern_to_send.gated)
      `uvm_info("gap_clock_seen", $sformatf(
        "%m kept %s between bursts, parked low %0d times and high %0d times",
        !pattern_to_send.high ? "low" : pattern_to_send.extra ?
        "high and low by turns, with a cycle more ahead of a high one" :
        "high and low by turns", parks[0], parks[1]), UVM_LOW)
    if (wrong > 0)
      `uvm_error("lfsr_pattern", $sformatf(
        "%m expected the bits of the spec's LFSR from the die, %0d UI differ",
        wrong))
  endtask

  // Drives the Lane values of one UI, which are low between the bursts
  task automatic put(link_pattern_t pattern_to_send, int ui, int length);
    int burst          = pattern_to_send.request.burst;
    int burst_position = ui < length ? ui % (burst + pattern_to_send.request.idle) : burst;
    frame = burst_position < burst && burst_position % GROUP_UI < VALID_UI;
    bits  = burst_position < burst ? wanted.next() & pattern_to_send.lanes : '0;
  endtask

  // Low park follows an even number of edges and a high one an odd number.
  // The postamble has a fixed length, so ahead of a high park its last falling
  // edge is delayed until the clock goes low for the next burst. A remote that
  // sends one more rising edge instead has a cycle too many, which a test can
  // request. After the last burst the clock always stays low, as the training
  // state requires, and after a gap it runs from the first UI of the next
  // burst.
  task automatic move_gate(link_pattern_t pattern_to_send, int ui);
    int burst = pattern_to_send.request.burst;
    int period = burst + pattern_to_send.request.idle;
    int last_ui = period * pattern_to_send.request.iterations - pattern_to_send.request.idle;
    bit in_gap = ui < last_ui;
    int burst_position = in_gap ? ui % period : ui - last_ui + burst;
    logic next = in_gap && pattern_to_send.high && parks[0] == parks[1];
    int later = !next ? 0 : pattern_to_send.extra ? 1 : -1;
    if (gate && burst_position == burst + pattern_to_send.postamble - 1 + later &&
        (!in_gap || has_room(pattern_to_send))) begin
      gate  = 1'b0;
      level = next;
      if (in_gap) parks[next]++;
    end
    if (in_gap && burst_position == period - pattern_to_send.lead_in) level = 1'b0;
    if (in_gap && burst_position == period - 1) gate = 1'b1;
  endtask

  // Returns whether the clock can stop between two bursts, for whole groups
  function automatic bit has_room(link_pattern_t pattern_to_send);
    int idle_left_ui = int'(pattern_to_send.request.idle) - int'(pattern_to_send.postamble);
    return idle_left_ui >= GROUP_UI && idle_left_ui % GROUP_UI == 0 &&
        pattern_to_send.request.burst % 2 == 0;
  endfunction
endmodule
