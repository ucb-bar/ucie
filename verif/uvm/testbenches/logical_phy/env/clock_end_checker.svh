// Last edge of the forwarded clock before PHYRETRAIN, at the pins of the
// controller. After a burst it is the last edge of the postamble, exact to the
// UI in each state. A clock parked high still falls once, because strobe mode
// parks it high in alternation and PHYRETRAIN requires it low. The spec defines
// no time for a clock that was free-running. The latest time that is visible to
// the remote is checked by held_clock_checker. This rule only detects a change
// of the design. Its limit is the longer of two paths, so one additional word
// may remain undetected
class clock_end_checker extends uvm_component;
  typedef enum int {ClockEndAfterBurst, ClockEndFreeRunning} clock_end_e;

  virtual word_port_if word_port_vif;
  local virtual control_if control_vif;

  forwarded_clock_checker clock;

  // Structure of this design. The level that enables the free-running clock
  // passes two flops of the controller and four of the words, and the state
  // that starts the postamble takes three words
  localparam realtime LEVEL_TIME = 2 * logical_phy_config::CLOCK_PERIOD;
  localparam int unsigned LEVEL_WORDS = 4;
  localparam int unsigned STATE_WORDS = 3;

  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] PHYRETRAIN_CODE = 6;

  local bit is_ending;
  local bit ran_free;
  local bit is_reported;
  local bit is_failure_reported;
  local realtime left_at;
  local int unsigned postamble;
  local int unsigned edges_pending;

  local realtime word_began;
  local realtime last_edge;
  local realtime last_valid;
  local bit last_level;
  local int unsigned idle_ui_counted;
  int unsigned ends_judged[clock_end_e];

  `uvm_component_utils(clock_end_checker)

  covergroup ends with function sample(clock_end_e kind, int unsigned word_port_vif);
    option.per_instance = 1;
    option.comment = "The clock stops on the way into PHYRETRAIN";
    behind: coverpoint kind;
    setting: coverpoint word_port_vif {
      bins none = {0};
      bins some = {[1:31]};
    }
    both: cross behind, setting {
      // Postamble of the spec lasts at most 4 ns, and a message of 80 ns is
      // always sent between the last burst and PHYRETRAIN
      ignore_bins is_over = binsof(behind) intersect {ClockEndAfterBurst} &&
                            binsof(setting.none);
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ends = new();
  endfunction

  // Time from the change of the state to the last edge of a clock that was
  // free-running
  static function realtime longest_run(int unsigned postamble,
                                       realtime ui_time);
    realtime level = LEVEL_TIME + LEVEL_WORDS * WORD_UI * ui_time;
    realtime word_port_vif = (STATE_WORDS * WORD_UI + postamble) * ui_time;
    return level > word_port_vif ? level : word_port_vif;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control",
                                                  control_vif) ||
        !uvm_config_db #(virtual word_port_if)::get(this, "", "words", word_port_vif))
      `uvm_fatal("missing_interface", "an interface of the pins is missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      follow_state();
    join_none
    forever begin
      @(word_port_vif.transmit_cb);
      judge_word(word_port_vif.transmit_cb.transmit_valid,
                 word_port_vif.transmit_cb.transmit_clock_p,
                 ($realtime - word_began) / WORD_UI);
      word_began = $realtime;
    end
  endtask

  local task follow_state();
    logic [3:0] last = control_vif.link_state;
    forever begin
      @(control_vif.link_state);
      is_ending = control_vif.link_state === PHYRETRAIN_CODE &&
                  last === ACTIVE_CODE;
      last = control_vif.link_state;
      if (is_ending) begin_end();
    end
  endtask

  local function void begin_end();
    left_at = $realtime;
    ran_free = clock.may_run_free();
    is_reported = 0;
    is_failure_reported = 0;
    if (ran_free || edges_pending > 0) begin
      clock_end_e kind = ran_free ? ClockEndFreeRunning : ClockEndAfterBurst;
      judging_log::note(get_name());
      ends_judged[kind]++;
      ends.sample(kind, control_vif.postamble_words);
    end
  endfunction

  // Word ends at this time
  local function void judge_word(logic [WORD_UI-1:0] valid,
                                 logic [WORD_UI-1:0] clock_p, realtime ui_time);
    bit word_has_edge = 0;
    for (int unsigned ui = 0; ui < WORD_UI; ui++) begin
      realtime now = word_began + ui * ui_time;
      bit has_edge = clock_p[ui] !== last_level;
      bit leaves_rest = last_level && idle_ui_counted >= WORD_UI;
      last_level = clock_p[ui] === 1;
      idle_ui_counted = has_edge ? 0 : idle_ui_counted + 1;
      if (has_edge) begin
        last_edge = now;
        word_has_edge = 1;
      end
      if (valid[ui] === 1) begin
        last_valid = now + ui_time;
        postamble = clock.postamble_ui();
        edges_pending = GROUP_UI / 2 + postamble;
      end else if (edges_pending > 0) edges_pending--;
      else if (is_ending && has_edge && now > left_at && !leaves_rest)
        judge_edge(now, ui_time);
    end
    if (is_ending && !is_failure_reported && !word_has_edge) tell(ui_time);
  endfunction

  local function void judge_edge(realtime now, realtime ui_time);
    if (is_reported) return;
    if (!ran_free) begin
      is_reported = 1;
      `uvm_error("clock_ends_with_postamble", $sformatf(
          "expected no clock edge %0d UI after Valid, actual one after %0d UI",
          GROUP_UI / 2 + postamble, ui_between(last_valid, now, ui_time)))
    end else if (now > left_at + longest_run(postamble, ui_time)) begin
      is_reported = 1;
      `uvm_error("free_running_clock_end_as_configured", $sformatf(
          "expected no clock edge %0.1f ns after Active, actual one at %0.1f",
          longest_run(postamble, ui_time) / 1ns, (now - left_at) / 1ns))
    end
  endfunction

  local function int ui_between(realtime from, realtime to, realtime ui_time);
    return int'((to - from) / ui_time);
  endfunction

  // Reported once after the clock was static for a word
  local function void tell(realtime ui_time);
    is_failure_reported = 1;
    `uvm_info("clock_end_time", $sformatf(
        "%0d words, free %0d, last edge %0d UI after Active, %0d after Valid",
        control_vif.postamble_words, ran_free,
        ui_between(left_at, last_edge, ui_time),
        ui_between(last_valid, last_edge, ui_time)), UVM_LOW)
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    foreach (ends_judged[kind])
      `uvm_info("clock_ends_summary", $sformatf("%0d %s", ends_judged[kind],
                                        kind.name()), UVM_LOW)
  endfunction
endclass
