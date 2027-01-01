// Passive agent for the wires from one die to the other
package link_agent_pkg;
  import uvm_pkg::*;
  import sb_msg_pkg::*;
  `include "uvm_macros.svh"

  parameter int LINK_DATA_LANES = 16;
  parameter int LINK_VALID      = LINK_DATA_LANES;
  parameter int LINK_TRACK      = LINK_DATA_LANES + 1;
  parameter int LINK_LANES      = LINK_DATA_LANES + 2;

  // Transmitters are these Lanes and the clock pair
  parameter int LINK_CLK_P         = LINK_LANES;
  parameter int LINK_CLK_N         = LINK_LANES + 1;
  parameter int LINK_DRIVERS       = LINK_LANES + 2;
  parameter int LINK_DRIVER_GROUPS = 5;

  // A longer time without an edge isn't a UI of a running clock, not even with
  // a poor duty cycle
  parameter real LINK_PARK_UI = 1.5;

  // Pulse shorter than this fraction of a UI was cut off
  parameter real LINK_RUNT_UI = 0.5;

  // Without an edge for this long a clock or Track is idle at every rate
  parameter realtime LINK_REST = 2ns;

  // With a clock at a quarter of the rate, N follows P one UI later, which is
  // 31 ps or more. At half the rate the two switch together, except for a small
  // skew.
  parameter realtime LINK_PHASE_LEAST = 15ps;

  // Value for a Lane that hasn't been measured
  parameter real LINK_NO_MARGIN = 1.0e9;

  // Clock position on the wires. Lead is the shortest time from a data edge to
  // the next clock edge, lag from a clock edge to the next data edge.
  typedef struct {
    realtime start;
    real     lead    [LINK_LANES];
    real     lag     [LINK_LANES];
    longint  toggles [LINK_LANES];
    longint  clk_edges;
    longint  ui_count;
    real     ui_sum;
    real     ui_min;
    real     ui_max;
    int      gaps;
    int      runts;
  } link_stats_t;

  // One period with the clock parked, or one pulse that was cut short, and the
  // burst ahead of it. The lead is the time from the burst's first clock edge
  // to its first Valid.
  typedef struct {
    realtime start;
    realtime length;
    logic    level_p;
    logic    level_n;
    realtime last_ui;
    int      burst_edges;
    int      burst_groups;

    // Clock edges since Valid last rose in the burst
    int  idle_edges;
    real lead;
  } link_gap_t;

  // Bits to flip in the next sideband packet whose header matches under the
  // care mask, and in the data that follows it
  parameter int SB_PACKET_BITS = 64;
  typedef struct packed {
    logic [SB_PACKET_BITS-1:0] flip;
    logic [SB_PACKET_BITS-1:0] data_flip;
    logic [SB_PACKET_BITS-1:0] match;
    logic [SB_PACKET_BITS-1:0] care;
  } sb_edit_t;

  // Data field of a request for a test of the clock against the data
  typedef struct packed {
    logic [3:0]  reserved;
    logic        aggregate;
    logic [15:0] iterations;
    logic [15:0] idle;
    logic [15:0] burst;
    logic        burst_mode;
    logic [3:0]  clock_phase;
    logic [2:0]  valid_pattern;
    logic [2:0]  data_pattern;
  } test_request_t;
  parameter logic [2:0] PATTERN_LFSR    = 3'd0;
  parameter logic [2:0] PATTERN_LANE_ID = 3'd1;

  // Pattern that the testbench sends in place of the die's pattern
  typedef struct {
    test_request_t request;
    realtime       ui;

    // Data Lanes in use. All others stay low
    logic [LINK_DATA_LANES-1:0] lanes;
    bit                         gated;

    // UI of clock after a burst until the clock stops
    int unsigned   postamble;

    // Set if the clock parks alternately high and low between bursts, and the
    // number of UI that it is low before it starts from a high park
    bit            high;

    // One more rising clock edge after the postamble, ahead of a high park
    bit          extra;
    int unsigned lead_in;

    // Die sends no pattern itself and only its clock has to run
    bit            alone;
  } link_pattern_t;

  typedef struct packed {
    logic [SB_PACKET_BITS-1:0] header;
    logic                      has_data;
    logic [SB_PACKET_BITS-1:0] data;
  } sb_raw_t;

  // Lanes of the sender that weren't low where the spec requires it
  typedef struct {
    realtime moment;
    logic [LINK_LANES-1:0] lanes;
  } lane_stray_t;

  // One wire of the clock repair pattern, measured by its falling edges. N is
  // parked high before and after the pattern, so its rising edges don't mark
  // the cycles. A burst ends with an idle time longer than one period.
  typedef struct {
    int      bursts;
    int      cycles;
    int      fewest;
    int      most;
    realtime last_rise;
    realtime last_fall;
    realtime shortest_rest;
    realtime longest_rest;
    realtime longest_high;
  } clk_pattern_t;

  // Valid frames since the count was cleared
  typedef struct {
    int      frames;
    realtime last_rise;
    realtime shortest_high;
    realtime longest_high;
    realtime shortest_period;
    realtime longest_period;
    int      clk_edges;
  } valid_pattern_t;

  // Transmitters that stopped driving their Lanes at this time
  typedef struct {
    realtime moment;
    logic [LINK_DRIVERS-1:0] released;
  } lane_drive_t;

  `include "training_pattern.svh"
  `include "sb_packet.svh"
  `include "link_window.svh"
  `include "clk_gap_item.svh"
  `include "lane_drive_item.svh"
  `include "link_agent_cfg.svh"
  `include "sb_monitor.svh"
  `include "link_monitor.svh"
  `include "link_agent.svh"
endpackage
