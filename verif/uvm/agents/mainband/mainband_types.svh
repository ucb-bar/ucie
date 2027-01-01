// Wires of an x16 link. An x8 module connects only the lower half
parameter int unsigned DATA_LANES = 16;
parameter int unsigned HALF_LANES = DATA_LANES / 2;
parameter int unsigned QUARTER_LANES = DATA_LANES / 4;

// Valid frames, idle time and gated time all consist of whole groups
parameter int unsigned GROUP_UI = 8;
parameter int unsigned WORD_UI = verif_cfg_pkg::SER_RATIO;
parameter int unsigned GROUPS_PER_WORD = WORD_UI / GROUP_UI;
parameter bit [GROUP_UI-1:0] VALID_FRAME = 8'h0F;

parameter int unsigned HALF_RATE_POSTAMBLE = 16;
parameter int unsigned QUARTER_RATE_POSTAMBLE = 32;

typedef enum bit [3:0] {
  DataRate4Gt  = 4'h0,
  DataRate8Gt  = 4'h1,
  DataRate12Gt = 4'h2,
  DataRate16Gt = 4'h3,
  DataRate24Gt = 4'h4,
  DataRate32Gt = 4'h5,

  // Used only in the capabilities that a remote reports
  DataRate48Gt = 4'h6,
  DataRate64Gt = 4'h7
} data_rate_e;

// Place of an error on Valid, relative to the start of the next burst
typedef enum int {ValidErrorPlaceNone, ValidErrorPlaceEndOfBurst,
    ValidErrorPlaceIdle} valid_error_place_e;

// Working Lanes, in the encoding of the width messages
typedef enum bit [2:0] {
  LaneMapNone          = 3'b000,
  LaneMapLowerHalf     = 3'b001,
  LaneMapUpperHalf     = 3'b010,
  LaneMapAll           = 3'b011,
  LaneMapLowerQuarter  = 3'b100,
  LaneMapSecondQuarter = 3'b101
} lane_map_e;

typedef enum int {
  PatternKindLfsr,
  PatternKindLaneId,
  PatternKindValid,
  PatternKindClockRepair
} pattern_kind_e;

// Level of every Lane in one UI
typedef struct packed {
  bit [DATA_LANES-1:0] data;
  bit                  valid;
  bit                  track;
  bit                  clock_p;
  bit                  clock_n;
} lane_levels_s;

typedef bit [DATA_LANES-1:0] lane_set_t;
typedef int unsigned int_queue_t[$];

function automatic realtime unit_interval_of(data_rate_e rate);
  case (rate)
    DataRate4Gt:  return 0.25ns;
    DataRate8Gt:  return 0.125ns;
    DataRate12Gt: return 1ns / 12.0;
    DataRate16Gt: return 0.0625ns;
    DataRate24Gt: return 1ns / 24.0;
    default:      return 0.03125ns;
  endcase
endfunction

// Quarter rate clocking exists for the two highest rates only
function automatic bit may_run_quarter_rate(data_rate_e rate);
  return rate inside {DataRate24Gt, DataRate32Gt};
endfunction

function automatic lane_set_t lanes_of(lane_map_e map);
  case (map)
    LaneMapLowerHalf:     return 16'h00FF;
    LaneMapUpperHalf:     return 16'hFF00;
    LaneMapAll:           return 16'hFFFF;
    LaneMapLowerQuarter:  return 16'h000F;
    LaneMapSecondQuarter: return 16'h00F0;
    default:              return '0;
  endcase
endfunction

// Lane reversal reverses the order within the module, also when only some of
// its Lanes are in use
function automatic lane_set_t reverse_lanes(lane_set_t lanes,
                                            int unsigned module_lanes);
  lane_set_t reversed = '0;
  for (int unsigned i = 0; i < module_lanes; i++)
    reversed[module_lanes-1-i] = lanes[i];
  return reversed;
endfunction

// Phase 2 of a quarter rate clock follows a UI after phase 1
parameter int unsigned QUARTER_RATE_CYCLE_UI = 4;
parameter bit [QUARTER_RATE_CYCLE_UI-1:0] PHASE_1 = 4'b0011;
parameter bit [QUARTER_RATE_CYCLE_UI-1:0] PHASE_2 = 4'b0110;

// Levels of TCKP and TCKN
function automatic bit [1:0] running_clock(int unsigned ui,
                                           bit is_quarter_rate);
  if (is_quarter_rate)
    return {PHASE_1[ui % QUARTER_RATE_CYCLE_UI],
            PHASE_2[ui % QUARTER_RATE_CYCLE_UI]};
  return {!ui[0], ui[0]};
endfunction

// Both phases of a quarter rate clock park at one level
function automatic bit [1:0] parked_clock(bit is_high, bit is_quarter_rate);
  return {is_high, is_quarter_rate ? is_high : !is_high};
endfunction

function automatic int unsigned postamble_groups(bit is_quarter_rate);
  return (is_quarter_rate ? QUARTER_RATE_POSTAMBLE : HALF_RATE_POSTAMBLE) /
         GROUP_UI;
endfunction
