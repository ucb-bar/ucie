// Checks a die's transmitters against the spec's table of training states,
// during the whole state. A Lane is either off, or driven and low between the
// frames that Valid marks. The state is read from the die, as no message shows
// the exact time of the change. The requirements of each state are taken from
// the spec.
class lane_table_checker extends uvm_component;
  // ANY has no requirement. A REST_OFF Lane is driven only for a pattern, and a
  // REST_LOW clock doesn't run in this state.
  typedef enum int {LaneRuleAny, LaneRuleOff, LaneRuleDriven, LaneRuleLow, LaneRuleRestOff,
      LaneRuleRestLow} lane_rule_e;
  typedef struct {
    lane_rule_e data;
    lane_rule_e valid;
    lane_rule_e track;
    lane_rule_e clock;
  } row_t;
  typedef logic [LINK_DRIVERS-1:0] drivers_t;

  localparam row_t ALL_OFF  = '{LaneRuleOff, LaneRuleOff, LaneRuleOff, LaneRuleOff};
  localparam row_t ALL_LOW  = '{LaneRuleLow, LaneRuleLow, LaneRuleLow, LaneRuleDriven};
  localparam row_t STOPPED  = '{LaneRuleLow, LaneRuleLow, LaneRuleLow, LaneRuleRestLow};
  localparam row_t NO_RULES = '{LaneRuleAny, LaneRuleAny, LaneRuleAny, LaneRuleAny};

  // Maximum delay from the state to the wires, chosen by the testbench. A gated
  // clock first completes its postamble.
  localparam realtime  SETTLE_TIME = 100ns;
  localparam drivers_t DATA_PINS   = {UCIE_LANES{1'b1}};
  localparam realtime  LOOK_TIME   = 1ns;

  // Transmitters switch in the same time step in separate events
  localparam realtime AS_ONE      = 10ps;

  ucie_env_cfg       cfg;
  train_log          log;
  virtual link_if    link_vif;
  virtual phy_log_if phy_log_vif;

  local int unsigned visits [string];
  local realtime     slowest;
  local string       slowest_in;

  // Longest time that Valid was driven without a pattern in a state where it
  // turns off
  local realtime     longest_rest;

  // Groups whose error was already reported in this state
  local drivers_t    lanes_reported;

  // Data Lanes that turned off during a repair, and the number of judged
  // repairs
  local drivers_t    let_go_early;
  local int unsigned repairs;
  local int unsigned answers;
  local int unsigned narrowed;

  // Answers that were sent in TRAINERROR
  local int unsigned too_late;

  `uvm_component_utils(lane_table_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Clock Lane check of the spec has no rule for data and Valid on a
  // Standard Package, and ACTIVE has separate checkers. Track runs in the
  // calibration of the clock receiver.
  local static function row_t row_of(ltsm_state_e state);
    case (state)
      LtsmStateReset, LtsmStateSbinit, LtsmStateParam, LtsmStateCal, LtsmStateTxSelfCal,
      LtsmStateTrainError: return ALL_OFF;
      LtsmStateRepairVal:  return '{LaneRuleLow, LaneRuleRestOff, LaneRuleAny, LaneRuleDriven};
      LtsmStateRxClkCal:   return '{LaneRuleLow, LaneRuleLow, LaneRuleAny, LaneRuleDriven};
      LtsmStateSpeedIdle, LtsmStateRepair, LtsmStatePhyRetrain: return STOPPED;
      LtsmStateReversalMb, LtsmStateRepairMb, LtsmStateValVref, LtsmStateDataVref,
      LtsmStateValTrainCenter,
      LtsmStateValTrainVref, LtsmStateDataTrainCenter1, LtsmStateDataTrainVref, LtsmStateRxDeskew,
      LtsmStateDataTrainCenter2, LtsmStateLinkSpeed, LtsmStateLinkInit: return ALL_LOW;
      default: return NO_RULES;
    endcase
  endfunction

  task run_phase(uvm_phase phase);
    fork
      forever visit(ltsm_state_e'({3'b0, phy_log_vif.ltsm_state}));
      forever begin
        wait (log.width_rounds.size() > 0);
        check_answered(log.width_rounds.pop_front());
      end
    join
  endtask

  // Die sets its Lanes to the new width first and then answers the remote's
  // request, so they have to be correct at the first bit of the answer. A relay
  // forwards the answer later than the die sends it, so such a round isn't
  // judged. An answer that was still queued when the die entered TRAINERROR
  // isn't judged either, as all Lanes are off there.
  local function void check_answered(width_round_t round);
    drivers_t drivers_off;
    lanes_t   missing, driven;
    if (!cfg.shows_released_lanes() || link_vif.sb_relay) return;
    if (is_in(LtsmStateTrainError) && entered(LtsmStateTrainError) <= round.answered) begin
      too_late++;
      return;
    end
    drivers_off = link_vif.released_at(round.answered - sb_monitor::BIT_TIME / 2);
    missing     = drivers_off[UCIE_LANES-1:0] & pins_of(round.in_use);
    driven      = ~(drivers_off[UCIE_LANES-1:0] | pins_of(round.good));
    answers++;
    if (round.good != lanes_of(log.narrow ? LaneMapLanes0To7 : LaneMapAllLanes)) narrowed++;
    if (driven != 0)
      `uvm_error("lanes_off_with_degrade_answer", $sformatf(
        {"expected data Lanes 0x%0h off when the answer to the remote's degrade ",
         "request was sent, still driven"}, driven))
    if (missing != 0)
      `uvm_error("lanes_driven_with_degrade_answer", $sformatf(
        {"expected data Lanes 0x%0h driven when the answer to the remote's ",
         "degrade request was sent, they were off"}, missing))
  endfunction

  local function bit is_in(ltsm_state_e state);
    return phy_log_vif.ltsm_state === state[4:0];
  endfunction

  local function realtime entered(ltsm_state_e state);
    return phy_log_vif.entered_at[state[4:0]];
  endfunction

  local task visit(ltsm_state_e state);
    string   step;
    row_t    table_row = row_of(state);
    realtime start     = $realtime;
    link_vif.low_lanes = '0;
    lanes_reported     = '0;
    let_go_early       = '0;
    if (table_row == NO_RULES || $isunknown(phy_log_vif.ltsm_state)) begin
      @(phy_log_vif.ltsm_state);
      return;
    end
    while ($realtime - start < settle_time(table_row)) begin
      if (!is_in(state)) return;
      if (cfg.shows_released_lanes() && wrong_drive(table_row) != 0 &&
          $realtime - start > slowest) begin
        slowest    = $realtime - start;
        slowest_in = state.name();
      end
      #(LOOK_TIME);
    end
    if (!is_in(state)) return;
    step = state.name();
    if (!visits.exists(step)) visits[step] = 0;
    visits[step]++;
    link_vif.strays.delete();
    link_vif.low_lanes = LINK_LANES'(lanes_with(table_row, LaneRuleLow));
    fork begin
      fork
        // Expression is written out, as a wait isn't sensitive to signals
        // inside a function
        wait (phy_log_vif.ltsm_state !== state[4:0]);
        if (cfg.shows_released_lanes()) watch_drive(table_row, state);
        else wait (0);
        watch_levels(state);
        if (table_row.valid == LaneRuleRestOff && cfg.shows_released_lanes())
          watch_rest(state);
        else wait (0);
        if (table_row.clock == LaneRuleRestLow) watch_clock(state);
        else wait (0);
      join_any
      disable fork;
    end join
    link_vif.low_lanes = '0;
    if (state == LtsmStateRepair && cfg.shows_released_lanes() &&
        is_in(LtsmStateTxSelfCal)) check_given_up();
  endtask

  local function realtime settle_time(row_t table_row);
    int words = cfg.postamble_words[log.die_index] + 1;
    if (table_row.clock != LaneRuleRestLow) return SETTLE_TIME;
    return SETTLE_TIME + words * WORD_UI * link_vif.ui_or_slowest();
  endfunction

  // Returns the pins of the Lanes in use. If a die reverses its Lanes the first
  // one is last
  local function lanes_t used_pins();
    return pins_of(log.tx_lanes());
  endfunction

  local function lanes_t pins_of(lanes_t used);
    localparam int HALF = UCIE_LANES / 2;
    if (!link_vif.crossed) return used;
    if (log.narrow) used[HALF-1:0] = {<<{used[HALF-1:0]}};
    else used = {<<{used}};
    return used;
  endfunction

  local function drivers_t lanes_with(row_t table_row, lane_rule_e rule);
    drivers_t lanes = '0;
    if (table_row.data == rule)
      lanes[UCIE_LANES-1:0] = rule == LaneRuleOff ? '1 : used_pins();
    lanes[LINK_VALID] = table_row.valid == rule;
    lanes[LINK_TRACK] = table_row.track == rule;
    lanes[LINK_CLK_P] = table_row.clock == rule;
    lanes[LINK_CLK_N] = table_row.clock == rule;
    return lanes;
  endfunction

  // Die that drops some of its Lanes in this state may turn them off before
  // it reports them to the remote. At the end of the state the Lanes that it
  // reported as bad have to be off, and no Lane that stays in use may have been
  // off.
  local function void check_given_up();
    lanes_t early  = let_go_early[UCIE_LANES-1:0] & used_pins();
    lanes_t driven = ~(link_vif.released[UCIE_LANES-1:0] |
                       pins_of(log.good_tx_lanes()));
    repairs++;
    if (early != 0)
      `uvm_error("table_given_up", $sformatf(
        "expected data Lanes 0x%0h driven all through REPAIR, some were off",
        early))
    if (driven != 0)
      `uvm_error("table_still_on", $sformatf(
        "expected data Lanes 0x%0h off after REPAIR, still driven", driven))
  endfunction

  // Returns the Lanes that are driven but have to be off, and those that are
  // off but have to be driven
  local function drivers_t wrong_drive(row_t table_row);
    return driven_wrongly(table_row) | let_go_wrongly(table_row);
  endfunction

  local function drivers_t driven_wrongly(row_t table_row);
    return lanes_with(table_row, LaneRuleOff) & ~link_vif.released;
  endfunction

  local function drivers_t let_go_wrongly(row_t table_row);
    return (lanes_with(table_row, LaneRuleDriven) | lanes_with(table_row, LaneRuleLow) |
            lanes_with(table_row, LaneRuleRestLow)) & link_vif.released;
  endfunction

  local task watch_drive(row_t table_row, ltsm_state_e state);
    forever begin
      drivers_t driven, let_go;
      #(AS_ONE);
      driven = driven_wrongly(table_row) & ~lanes_reported;
      let_go = let_go_wrongly(table_row) & ~lanes_reported;
      if (state == LtsmStateRepair) begin
        let_go_early |= let_go & DATA_PINS;
        let_go       &= ~DATA_PINS;
      end
      lanes_reported  |= driven | let_go;
      if (driven != 0)
        `uvm_error("table_not_off", $sformatf(
          "expected %s off in %s, still driven", names(driven), state.name()))
      if (let_go != 0)
        `uvm_error("table_let_go", $sformatf(
          "expected %s driven in %s, the transmitters are off",
          names(let_go), state.name()))
      @(link_vif.released);
    end
  endtask

  // Pattern ends with its postamble, during which Valid has to be low and not
  // off. The transmitter is therefore idle once the clock is idle too. The spec
  // gives no time for turning it off or for turning it on ahead of a pattern.
  local task watch_rest(ltsm_state_e state);
    realtime at_rest = 0;
    forever begin
      #(LOOK_TIME);
      if (link_vif.in_frame || link_vif.released[LINK_VALID] ||
          $realtime - link_vif.t_clk < LINK_REST) at_rest = 0;
      else at_rest += LOOK_TIME;
      if (at_rest > longest_rest) longest_rest = at_rest;
      if (at_rest > SETTLE_TIME && !lanes_reported[LINK_VALID]) begin
        lanes_reported[LINK_VALID] = 1;
        `uvm_error("table_valid_on", $sformatf(
          "expected Valid off in %s without a pattern, driven for %0.0f ns",
          state.name(), at_rest / 1ns))
      end
    end
  endtask

  local task watch_levels(ltsm_state_e state);
    lane_stray_t seen;
    drivers_t    lanes;
    forever begin
      wait (link_vif.strays.size() > 0);
      seen  = link_vif.strays.pop_front();
      lanes = drivers_t'(seen.lanes) & ~lanes_reported;
      lanes_reported |= lanes;
      if (lanes != 0)
        `uvm_error("table_not_low", $sformatf(
          "expected %s low between the frames in %s, not so at %0.3f ns",
          names(lanes), state.name(), seen.moment / 1ns))
    end
  endtask

  // P and N are complementary with one clock phase, and both low with two.
  // While the rate changes, N may be changing between the two levels.
  local task watch_clock(ltsm_state_e state);
    forever begin
      #(AS_ONE);
      if (link_vif.tx_clk_p !== 1'b0 && !lanes_reported[LINK_CLK_P]) begin
        lanes_reported[LINK_CLK_P] = 1;
        `uvm_error("table_clock", $sformatf(
          "expected the clock idle low in %s, P is %b", state.name(),
          link_vif.tx_clk_p))
      end
      @(link_vif.tx_clk_p);
    end
  endtask

  local static function string names(drivers_t lanes);
    string text = "";
    if (lanes[UCIE_LANES-1:0] != 0)
      text = $sformatf("data Lanes %h", lanes[UCIE_LANES-1:0]);
    if (lanes[LINK_VALID]) text = {text, text == "" ? "" : ", ", "Valid"};
    if (lanes[LINK_TRACK]) text = {text, text == "" ? "" : ", ", "Track"};
    if (lanes[LINK_CLK_P]) text = {text, text == "" ? "" : ", ", "clock P"};
    if (lanes[LINK_CLK_N]) text = {text, text == "" ? "" : ", ", "clock N"};
    return text;
  endfunction

  function void report_phase(uvm_phase phase);
    string text = "";
    foreach (visits[state]) text = {text, $sformatf(" %s %0d", state, visits[state])};
    `uvm_info("lane_table", $sformatf(
      "states held against the table,%s, %0d repairs", text, repairs), UVM_LOW)
    `uvm_info("lane_table", $sformatf(
      {"%0d answers to a degrade request checked, %0d with released Lanes, and ",
       "%0d more ended in TRAINERROR"}, answers, narrowed, too_late), UVM_LOW)
    if (slowest_in != "")
      `uvm_info("lane_table", $sformatf(
        "transmitters followed the state after %0.0f ns at most, in %s",
        slowest / 1ns, slowest_in), UVM_LOW)
    `uvm_info("lane_table", $sformatf(
      "Valid was driven for %0.0f ns at most around the pattern of its check",
      longest_rest / 1ns), UVM_LOW)
  endfunction
endclass
