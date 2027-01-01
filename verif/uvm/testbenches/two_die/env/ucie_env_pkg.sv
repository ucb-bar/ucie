// Environment of two dies connected at the bumps
package ucie_env_pkg;
  import uvm_pkg::*;
  import tl_agent_pkg::*;
  import link_agent_pkg::*;
  import sb_msg_pkg::*;
  import fdi_agent_pkg::*;
  import word_agent_pkg::*;
  import phy_port_pkg::*;
  import ucie_reg_pkg::*;
  `include "uvm_macros.svh"

  parameter int NUM_DIES   = 2;
  parameter int UCIE_LANES = 16;

  // Valid marks groups of 8 UI, and a word of the controller contains four
  parameter int UI_PER_WORD     = 32;
  parameter int GROUP_UI        = 8;
  parameter int GROUPS_PER_WORD = UI_PER_WORD / GROUP_UI;

  // Rate codes of the capability and status registers
  typedef enum logic [3:0] {
    Rate4 = 4'd0,
    Rate8 = 4'd1,
    Rate12 = 4'd2,
    Rate16 = 4'd3,
    Rate24 = 4'd4,
    Rate32 = 4'd5
  } rate_e;

  // State codes that the training state machine reports in its error log
  // register
  typedef enum logic [7:0] {
    LtsmStateReset = 8'h00,
    LtsmStateSbinit = 8'h01,
    LtsmStateParam = 8'h02,
    LtsmStateCal = 8'h03,
    LtsmStateRepairClk = 8'h04,
    LtsmStateRepairVal = 8'h05,
    LtsmStateReversalMb = 8'h06,
    LtsmStateRepairMb = 8'h07,
    LtsmStateValVref = 8'h08,
    LtsmStateDataVref = 8'h09,
    LtsmStateSpeedIdle = 8'h0A,
    LtsmStateTxSelfCal = 8'h0B,
    LtsmStateRxClkCal = 8'h0C,
    LtsmStateValTrainCenter = 8'h0D,
    LtsmStateValTrainVref = 8'h0E,
    LtsmStateDataTrainCenter1 = 8'h0F,
    LtsmStateDataTrainVref = 8'h10,
    LtsmStateRxDeskew = 8'h11,
    LtsmStateDataTrainCenter2 = 8'h12,
    LtsmStateLinkSpeed = 8'h13,
    LtsmStateRepair = 8'h14,
    LtsmStatePhyRetrain = 8'h15,
    LtsmStateLinkInit = 8'h16,
    LtsmStateActive = 8'h17,
    LtsmStateTrainError = 8'h18,
    LtsmStateL1L2 = 8'h19
  } ltsm_state_e;

  parameter string STATE_PREFIX = "LtsmState";

  typedef bit [UCIE_LANES-1:0] lanes_t;

  // Sets of data Lanes that a die can report to its remote
  typedef enum logic [2:0] {
    LaneMapNoLanes = 3'b000,
    LaneMapLanes0To7 = 3'b001,
    LaneMapLanes8To15 = 3'b010,
    LaneMapAllLanes = 3'b011,
    LaneMapLanes0To3 = 3'b100,
    LaneMapLanes4To7 = 3'b101
  } lane_map_e;

  function automatic lanes_t lanes_of(lane_map_e lane_map);
    case (lane_map)
      LaneMapLanes0To7:  return 16'h00ff;
      LaneMapLanes8To15: return 16'hff00;
      LaneMapAllLanes:  return 16'hffff;
      LaneMapLanes0To3:  return 16'h000f;
      LaneMapLanes4To7:  return 16'h00f0;
      default:    return 16'h0000;
    endcase
  endfunction

  // Returns the largest set of Lanes that a link can use if these data wires
  // are open
  function automatic lane_map_e widest_map(lanes_t open, bit narrow);
    lane_map_e wide [$] = narrow ? '{LaneMapLanes0To7, LaneMapLanes0To3, LaneMapLanes4To7} :
                                   '{LaneMapAllLanes, LaneMapLanes0To7, LaneMapLanes8To15};
    foreach (wide[i]) if ((open & lanes_of(wide[i])) == 0) return wide[i];
    return LaneMapNoLanes;
  endfunction

  // One round in which a die drops Lanes, with the start of its answer to the
  // remote. Lanes in use are those that both dies found good. Good Lanes are
  // those that the die found in its own test.
  typedef struct {
    realtime answered;
    lanes_t  in_use;
    lanes_t  good;
  } width_round_t;

  // Forwarded clock either never stops or parks after each burst
  typedef enum int {ClkModeRunning, ClkModeGated} clk_mode_e;

  // The two states in which software takes a link down
  typedef enum int {LinkDownStays, LinkDownReset, LinkDownDisabled} link_down_e;

  function automatic int rate_gts(rate_e rate);
    case (rate)
      Rate4:  return 4;
      Rate8:  return 8;
      Rate12: return 12;
      Rate16: return 16;
      Rate24: return 24;
      Rate32: return 32;
      default: return 0;
    endcase
  endfunction

  // Returns the step name as used in the training messages
  function automatic string step_name(ltsm_state_e state);
    string state_name = state.name();
    state_name = state_name.substr(STATE_PREFIX.len(), state_name.len() - 1);
    return state_name.toupper();
  endfunction

  // Test that software runs with its own settings
  typedef struct {
    bit            runs;
    test_request_t request;
  } debug_test_t;

  // Valid marks groups of 8 UI, so no burst can end within one. A pattern
  // without bursts may have any length, and continues to the end of its last
  // group. The controller adds a limit that isn't in the spec. A burst can't
  // begin in the 32 UI that contain the end of the previous one.
  parameter int WORD_UI        = 32;
  parameter int WHOLE_BURST_UI = 8;

  // Returns the number of UI that a burst leaves empty in its last 32
  function automatic int left_over(int burst);
    return (WORD_UI - burst % WORD_UI) % WORD_UI;
  endfunction
  function automatic bit can_send(test_request_t request);
    if (request.burst == 0 || request.iterations == 0) return 0;
    if (!request.burst_mode) return 1;
    if (request.idle < left_over(request.burst)) return 0;
    return request.burst % WHOLE_BURST_UI == 0;
  endfunction

  // Returns whether a pattern can pass by the spec, whatever its idle time is.
  // The die of the design needs enough idle time to fill the last 32 UI of a
  // burst, which the list entries for this limit show.
  function automatic bit can_pass(test_request_t request);
    return request.burst != 0 && request.iterations != 0 &&
           (!request.burst_mode || request.burst % WHOLE_BURST_UI == 0);
  endfunction

  typedef class train_log;

  `include "known_limit_messages.svh"
  `include "run_outcome.svh"
  `include "run_progress.svh"
  `include "ucie_env_cfg.svh"
  `include "train_step.svh"
  `include "train_log.svh"
  `include "tl_scoreboard.svh"
  `include "traffic_flow_checker.svh"
  `include "word_scoreboard.svh"
  `include "recal_checker.svh"
  `include "word_stage_checker.svh"
  `include "phase_write_log.svh"
  `include "clk_mode_checker.svh"
  `include "link_life_coverage.svh"
  `include "train_wire_checker.svh"
  `include "lane_drive_checker.svh"
  `include "lane_table_checker.svh"
  `include "stay_checker.svh"
  `include "down_order_checker.svh"
  `include "link_status_checker.svh"
  `include "init_pattern_checker.svh"
  `include "lane_width_checker.svh"
  `include "rx_clk_cal_checker.svh"
  `include "link_down_checker.svh"
  `include "pm_checker.svh"
  `include "rdi_pm_checker.svh"
  `include "one_request_checker.svh"
  `include "adapter_answer_checker.svh"
  `include "reg_access_checker.svh"
  `include "unheard_checker.svh"
  `include "out_of_reset_checker.svh"
  `include "active_order_checker.svh"
  `include "rdi_active_checker.svh"
  `include "test_request_checker.svh"
  `include "pattern_checker.svh"
  `include "main_clock_log.svh"
  `include "rate_change_checker.svh"
  `include "reset_exit_checker.svh"
  `include "sbinit_checker.svh"
  `include "raw_format_checker.svh"
  `include "param_checker.svh"
  `include "end_checker.svh"
  `include "ucie_virtual_sequencer.svh"
  `include "link_coverage.svh"
  `include "ucie_env.svh"
endpackage
