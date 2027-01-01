typedef enum int {
  PhySettingReachesPhy,
  PhySettingWidthWithinMaximum,
  PhySettingResumeReachesPhy,
  PhySettingResumeHasCause,
  PhySettingResumeOverOnceDone,
  PhySettingResumeCountsInPauseOnly,
  PhySettingResumeReads0InNewPause,
  PhySettingWorkingLanesShown,
  PhySettingTerminationByRegisters,
  PhySettingAggregateThresholdGiven,
  PhySettingThresholdsReadBack,
  PhySettingChipChoiceReachesPhy
} phy_setting_rule_e;

// PHY has to get the values that software reads in the PHY settings of the
// spec registers. These are the training patterns and counts, the error
// thresholds, the Lane mask, the first state to stop in, the repair at runtime,
// the equalizer and the target width. The Protocol Layer gets its report
// enables in the same way, and the chip has three choices of its own
class phy_setting_checker extends adapter_checker #(phy_setting_rule_e);
  // Limit of the testbench for a write to show on the pins
  localparam int unsigned SETTING_CLOCKS = 8;

  typedef bit [31:0] word_t;

  localparam int unsigned RESUME = 5;
  localparam int unsigned RESUME_BYTE = 0;

  // Values in the position that the field has in Link Control
  localparam word_t WIDTH_X16 = 'h2 << 2;
  localparam word_t WIDTH_X8 = 'h1 << 2;
  localparam word_t LANES_0_TO_15 = 'h3 << 2;

  // 1 was written to the resume bit since the PHY last continued
  protected bit was_resumed;

  // Clock edges around the present or the last pause
  protected realtime paused_at = -1;
  local realtime pause_ended_at = -1;
  local bit was_taken;

  // `resumed_at` has the time at which the registers accepted each write of a
  // 1. `writes_at_start` counts those in the last clock before a pause, which
  // may fall before or after its start
  local realtime resumed_at[$];
  local int unsigned writes_at_start;

  // PHY was paused and received the request to continue
  local realtime heard_at = -1;

  // Last values that software read in the registers that control the
  // termination. A value is removed once the register may have been written
  // since
  local word_t last_read[bit [ADDRESS_BITS-1:0]];

  // Last thresholds that software wrote, as long as no other write and no reset
  // has changed them
  local word_t thresholds;

  // Link reset by software, and the time at which it ended
  local bit      is_held;
  local realtime let_go_at = -1s;
  local bit    thresholds_known;

  // Register holds the last result of the PHY or its default
  local bit    lanes_known;
  local word_t lanes;

  uvm_analysis_imp_bus #(register_bus_item, phy_setting_checker) bus_imp;
  uvm_analysis_imp_protocol #(sideband_packet, phy_setting_checker)
      protocol_imp;
  virtual phy_setting_if phy_setting_vif;

  // Whether the Transmitter has an equalizer, from the last read of software.
  // Without an equalizer the bit has no effect
  typedef enum int {AbilityIsUnknown, AbilityIsAble, AbilityIsUnable} ability_e;
  local ability_e can_equalize;

  // Maximum link width from the last read of software, until it may have
  // changed
  local bit [2:0] max_width;
  local bit       max_width_known;

  local realtime written_at[SETTING_WORD_COUNT];

  // Pins are undefined before the end of the first reset
  protected bit has_started;

  covergroup words with function sample(setting_word_e word, bit is_default);
    option.per_instance = 1;
    option.comment = "settings of the PHY, by register";
    which: coverpoint word;
    value: coverpoint is_default;
    both: cross which, value;
  endgroup

  covergroup widths with function sample(bit wants_x8, bit allows_x8);
    option.per_instance = 1;
    option.comment = "8 Lanes as the target and as the most there may be";
    target: coverpoint wants_x8;
    maximum: coverpoint allows_x8;
    both: cross target, maximum;
  endgroup

  covergroup terminations with function sample(terminations_s expected);
    option.per_instance = 1;
    option.comment = "termination of both Receivers";
    ours: coverpoint expected.of_this_die;
    of_remote: coverpoint expected.of_remote;
    both: cross ours, of_remote;
  endgroup

  `uvm_component_utils(phy_setting_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    protocol_imp = new("protocol_imp", this);
    words = new();
    widths = new();
    terminations = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_setting_if)::get(
            this, "", "phy_settings", phy_setting_vif))
      `uvm_fatal("no_interface", "no phy_setting_if named phy_settings")
  endfunction

  virtual function string rule_name(phy_setting_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    has_started = 1;

    // Settings are registers, so they keep their values through a reset of
    // the controller
    if (link.registers_survived) return;
    foreach (written_at[i]) written_at[i] = $realtime;
    lanes_known = 0;
    thresholds_known = 0;
    can_equalize = AbilityIsUnknown;
    max_width_known = 0;
    last_read.delete();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (writes_at_start != 0)
      `uvm_info("resume_at_start", $sformatf(
          "%0d times in the last clock before a pause, left open",
          writes_at_start), UVM_LOW)
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      follow_resume();
      follow_resume_end();
      follow_pauses();
      follow_word();
      follow_lanes();
      follow_chip();
    join
  endtask

  // Software and the remote may write the register, and then it holds their
  // value
  local task follow_lanes();
    forever begin
      @(posedge phy_setting_vif.lanes_change);
      lanes_known = 0;
      #(SETTING_CLOCKS * cfg.clock_period);
      if (is_held || let_go_at + 2 * SETTING_CLOCKS * cfg.clock_period >
                     $realtime) continue;
      lanes = phy_setting_vif.lanes_found;
      lanes_known = 1;
    end
  endtask

  local task follow_chip();
    forever begin
      @(phy_setting_vif.chosen_by_chip);
      #(SETTING_CLOCKS * cfg.clock_period);
      judge_chip_choice(phy_setting_vif.choice_given);
    end
  endtask

  protected virtual function void judge_chip_choice(logic [11:0] actual);
    `AGENT_CHECK_RULE(PhySettingChipChoiceReachesPhy, actual === phy_setting_vif.chosen_by_chip,
                ("expected 0x%0h from the chip's pins, actual 0x%0h",
                 phy_setting_vif.chosen_by_chip, actual))
  endfunction

  local task follow_resume();
    forever begin
      realtime paused_then;
      @(posedge phy_setting_vif.resume_request);
      if (!has_started) continue;
      paused_then = phy_setting_vif.is_paused ? paused_at : -1;

      // The bus reports a write once it has ended, which may be after its
      // effect
      #(SETTING_CLOCKS * cfg.clock_period);
      note_resume_request(paused_then);
    end
  endtask

  protected virtual function void note_resume_request(realtime paused_then);
    `AGENT_CHECK_RULE(PhySettingResumeHasCause,
                was_resumed && (paused_then < 0 || was_told_since(paused_then)),
                ("expected no word to go on without a write, actual one"))
  endfunction

  // "When training has paused, ... hardware resumes training on" a "0b-to-1b
  // transition", so a write from before the pause doesn't end it
  local task follow_pauses();
    forever begin
      @(posedge phy_setting_vif.is_paused);
      paused_at = $realtime;
      was_taken = 0;
      fork
        judge_pause_start(paused_at);
      join_none
      @(negedge phy_setting_vif.is_paused);
      pause_ended_at = $realtime;
    end
  endtask

  local task follow_word();
    fork
      forever begin
        @(negedge phy_setting_vif.clock);
        if (phy_setting_vif.is_paused && phy_setting_vif.resume_request === 1)
          heard_at = $realtime;
      end
      forever @(posedge phy_setting_vif.resume_done) was_taken = 1;
    join
  endtask

  // The bus reports a write once it has ended, so this check looks back
  local task judge_pause_start(realtime began);
    realtime seen_at = 0;
    repeat (SETTING_CLOCKS) begin
      @(negedge phy_setting_vif.clock);
      if (!phy_setting_vif.is_paused) break;
      if (phy_setting_vif.resume_request !== 1) continue;
      seen_at = $realtime;
      break;
    end
    #(SETTING_CLOCKS * cfg.clock_period);
    if (was_written_at(began)) writes_at_start++;
    else judge_no_old_word(seen_at != 0 && !was_told_between(began, seen_at));
  endtask

  protected virtual function void judge_no_old_word(bit is_there);
    `AGENT_CHECK_RULE(PhySettingResumeCountsInPauseOnly, !is_there,
                ("expected no word to go on from before the pause, %s",
                 "actual one"))
  endfunction

  protected function bit was_told_since(realtime since);
    return was_told_between(since, $realtime);
  endfunction

  local function bit was_told_between(realtime since, realtime last);
    foreach (resumed_at[i])
      if (resumed_at[i] > since && resumed_at[i] <= last) return 1;
    return 0;
  endfunction

  local function bit was_written_at(realtime moment);
    return moment inside {resumed_at};
  endfunction

  // Distance between a write and the message of the remote that ends a pause
  local function void note_place(realtime moment);
    realtime distance = moment - phy_setting_vif.remote_ended_at;
    int clocks = $rtoi(distance / cfg.clock_period +
                       (distance < 0 ? -0.5 : 0.5));
    if (phy_setting_vif.remote_ended_at < 0) return;
    case (clocks)
      -1: situation_log::note("resume_a_clock_before_the_last");
      0:  situation_log::note("resume_in_the_last_clock_of_a_pause");
      1:  situation_log::note("resume_a_clock_after_a_pause");
      default: ;
    endcase
  endfunction

  local task follow_resume_end();
    forever begin
      @(negedge phy_setting_vif.resume_done);
      was_resumed = 0;
      #(SETTING_CLOCKS * cfg.clock_period);
      if (!was_resumed) judge_resume_end(phy_setting_vif.resume_request);
    end
  endtask

  protected virtual function void judge_resume_end(logic request);
    `AGENT_CHECK_RULE(PhySettingResumeOverOnceDone, request === 0,
                ("expected the word to go on taken back, actual 0b%0b", request))
  endfunction

  // Remote and the Protocol Layer may write the register too, and the
  // answer arrives a little later
  virtual function void note_message(sideband_packet packet);
    note_other_write(packet);
  endfunction

  virtual function void write_protocol(sideband_packet packet);
    note_other_write(packet);
  endfunction

  local function void note_other_write(sideband_packet packet);
    if (!is_register_request(packet.opcode) || is_register_read(packet.opcode))
      return;
    was_resumed = 1;
    resumed_at.push_back($realtime);
    lanes_known = 0;
    thresholds_known = 0;
    can_equalize = AbilityIsUnknown;
    max_width_known = 0;
    last_read.delete();
  endfunction

  // Bit reads 0 again in this design, so each write of a 1 is a transition
  local function void note_resume(register_bus_item item);
    if (!item.byte_enable[RESUME_BYTE] || !item.data[RESUME]) return;
    was_resumed = 1;
    resumed_at.push_back(item.start_time);
    fork
      begin
        realtime settle_time = SETTING_CLOCKS * cfg.clock_period;
        realtime began = paused_at;
        bit was_paused = phy_setting_vif.is_paused || pause_ended_at > item.start_time;
        #(settle_time);
        note_place(item.start_time);

        // Remote may end the pause before the write reaches the PHY
        if (was_paused && item.start_time > began && paused_at == began &&
            (phy_setting_vif.is_paused || was_taken ||
             pause_ended_at - item.start_time >= settle_time))
          judge_resume(heard_at >= item.start_time);
      end
    join_none
  endfunction

  // Bit has to read 0 so that the next write is a transition
  local function void judge_resume_bit(register_bus_item item);
    if (!phy_setting_vif.is_paused || was_written_at(paused_at) ||
        item.start_time < paused_at + SETTING_CLOCKS * cfg.clock_period ||
        was_told_since(paused_at)) return;
    judge_bit_is_0(item.data[RESUME]);
  endfunction

  protected virtual function void judge_bit_is_0(logic shown);
    `AGENT_CHECK_RULE(PhySettingResumeReads0InNewPause, shown === 0,
                ("expected Resume Training 0 with no write in this pause, %s",
                 "actual 1"))
  endfunction

  protected virtual function void judge_resume(logic request);
    `AGENT_CHECK_RULE(PhySettingResumeReachesPhy, request === 1,
                ("expected the PHY to get a resume request, actual 0b%0b", request))
  endfunction

  // "If a bit is 1 it indicates the corresponding physical Lane is operational"
  protected virtual function void judge_lanes(word_t data);
    `AGENT_CHECK_RULE(PhySettingWorkingLanesShown, data == lanes,
                ("expected the Lanes 0x%0h, actual 0x%0h", lanes, data))
  endfunction

  // Link reset by software holds the settings at their defaults. The
  // defaults of the thresholds and of the Lane map are 0
  virtual function void note_register_event(adapter_register_event item);
    is_held = item.settings.link_reset;
    if (is_held == item.past_settings.link_reset) return;
    if (!is_held) let_go_at = $realtime;
    thresholds = 0;
    thresholds_known = 1;
    lanes = 0;
    lanes_known = 1;
    max_width_known = 0;
    last_read.delete();
    resumed_at.delete();
    foreach (written_at[i]) written_at[i] = $realtime;
  endfunction

  // Write of software that has no effect during the link reset or around its
  // end
  local function bit is_lost(register_bus_item item);
    return is_held || item.start_time < let_go_at + 2 * cfg.clock_period;
  endfunction

  // Both thresholds, including the one that no test of this design uses
  local function void follow_thresholds(register_bus_item item);
    if (item.address != SETTING_WORDS[SettingWordThreshold]) return;
    if (!item.is_write) begin
      if (thresholds_known) judge_thresholds(item.data);
      return;
    end
    thresholds_known = item.byte_enable == '1 && !is_lost(item);
    thresholds = item.data;
  endfunction

  protected virtual function void judge_thresholds(word_t data);
    `AGENT_CHECK_RULE(PhySettingThresholdsReadBack, data == thresholds,
                ("expected 0x%0h as written, actual 0x%0h", thresholds, data))
  endfunction

  // Each Receiver is terminated at the rates that software selects, unless its
  // own bit is 0
  local function void follow_termination(register_bus_item item);

    // Bit in the control register of the PHY may change with this write
    if (item.is_write && item.address == PART_CAPABILITY)
      last_read.delete(PHY_CONTROL);
    if (!(item.address inside {PHY_CONTROL, LINK_INTEGRATION,
                               TERMINATION_BY_RATE})) return;
    if (item.is_write) last_read.delete(item.address);
    else last_read[item.address] = item.data;
    if (item.is_write || last_read.size() != 3) return;
    fork
      begin
        realtime settle_time = SETTING_CLOCKS * cfg.clock_period;
        realtime asked = $realtime;
        #(settle_time);
        if (last_read.size() == 3 &&
            phy_setting_vif.speed_changed_at < asked - settle_time)
          judge_termination(phy_setting_vif.terminated);
      end
    join_none
  endfunction

  protected virtual function void judge_termination(terminations_s actual);
    word_t rates = last_read[TERMINATION_BY_RATE];
    terminations_s expected;
    expected.of_this_die = last_read[PHY_CONTROL][TERMINATION] &&
                           rates[phy_setting_vif.speed];
    expected.of_remote = last_read[LINK_INTEGRATION][REMOTE_MAY_TERMINATE] &&
                         rates[REMOTE_RATES_LSB + phy_setting_vif.speed];
    terminations.sample(expected);
    `AGENT_CHECK_RULE(PhySettingTerminationByRegisters, actual === expected,
                ("expected %p at rate %0d, actual %p", expected, phy_setting_vif.speed,
                 actual))
  endfunction

  // Capability register of the part also determines this capability
  local function void follow_max_width(register_bus_item item);
    if (item.is_write && item.address inside {LINK_CAPABILITY, PART_CAPABILITY})
    begin
      max_width_known = 0;
      written_at[SettingWordTargetWidth] = $realtime;
    end else if (item.address == LINK_CAPABILITY) begin
      max_width = item.data[MAX_WIDTH_LSB +: $bits(max_width)];
      max_width_known = 1;
    end
  endfunction

  virtual function void write_bus(register_bus_item item);
    if (item.address == PART_CAPABILITY && item.is_write)
      can_equalize = AbilityIsUnknown;
    if (item.address == PHY_CAPABILITY && !item.is_write &&
        item.is_denied === 0)
      can_equalize = item.data[EQUALIZER] ? AbilityIsAble : AbilityIsUnable;
    if (item.is_denied === 0) follow_max_width(item);
    if (item.is_denied === 0) follow_termination(item);
    if (item.is_denied === 0) follow_thresholds(item);
    if (item.address == LANE_MAP && item.is_denied === 0) begin
      if (item.is_write) lanes_known = 0;
      else if (lanes_known && !phy_setting_vif.lanes_change) judge_lanes(item.data);
    end
    foreach (SETTING_WORDS[i])
      if (item.address == SETTING_WORDS[i] && item.is_denied === 0) begin
        if (item.is_write) begin
          written_at[i] = $realtime;
          if (i == SettingWordInitialization) note_resume(item);
        end
        else begin
          if (i == SettingWordInitialization) judge_resume_bit(item);
          judge_later(setting_word_e'(i), item);
        end
      end
  endfunction

  // Remote may write as well, which shows as a change of the pins
  local function void judge_later(setting_word_e word, register_bus_item item);
    fork
      begin
        realtime settle_time = SETTING_CLOCKS * cfg.clock_period;
        realtime began = item.start_time - settle_time;
        #(settle_time);
        if (phy_setting_vif.changed_at < began && written_at[word] < began &&
            is_judged(word, item.data))
          judge(word, item.data);
      end
    join_none
  endfunction

  // PHY gets the width as a code of the Lanes, 001b for Lanes 0 to 7 and
  // 011b for all 16. An x8 module has no narrower target, so it always gets the
  // code for all of its Lanes
  local function word_t pins_for(setting_word_e word, word_t data);
    word_t fields = data & SETTING_BITS[word];

    // Test that compares each Lane gets the threshold for single Lanes
    if (word == SettingWordThreshold)
      fields[31:16] = 16'(fields[15:4]);
    if (word == SettingWordEqualizer && can_equalize == AbilityIsUnable) return 0;
    if (word == SettingWordTargetWidth && IS_X8_MODULE) return LANES_0_TO_15;
    if (word == SettingWordTargetWidth)
      return has_x8_maximum() || fields == WIDTH_X8 ? WIDTH_X8 : LANES_0_TO_15;
    return fields;
  endfunction

  local function bit has_x8_maximum();
    return max_width_known && max_width == MAX_X8;
  endfunction

  // This die has at most 16 Lanes. A target of 8 Lanes is valid for any
  // maximum, and so is a maximum of 8 Lanes
  local function bit is_judged(setting_word_e word, word_t data);
    if (word == SettingWordEqualizer && can_equalize == AbilityIsUnknown) return 0;
    return word != SettingWordTargetWidth || IS_X8_MODULE || has_x8_maximum() ||
           (data & SETTING_BITS[word]) == WIDTH_X8 ||
           (data & SETTING_BITS[word]) == WIDTH_X16 && max_width_known &&
           max_width <= WIDEST_LISTED;
  endfunction

  protected virtual function void judge(setting_word_e word, word_t data);
    word_t expected = pins_for(word, data);
    words.sample(word, (data & SETTING_BITS[word]) == SETTING_DEFAULTS[word]);
    if (word == SettingWordTargetWidth && max_width_known)
      widths.sample((data & SETTING_BITS[word]) == WIDTH_X8, has_x8_maximum());
    if (word == SettingWordTargetWidth && has_x8_maximum() && !IS_X8_MODULE)
      judge_width(phy_setting_vif.given[word]);
    else if (word == SettingWordThreshold && phy_setting_vif.compares_all_lanes)
      judge_aggregate(data);
    else
      `AGENT_CHECK_RULE(PhySettingReachesPhy, phy_setting_vif.given[word] === expected,
                  ("expected the PHY to get 0x%0h of %s, actual 0x%0h", expected,
                   word.name(), phy_setting_vif.given[word]))
  endfunction

  protected virtual function void judge_width(word_t given);
    `AGENT_CHECK_RULE(PhySettingWidthWithinMaximum, given === WIDTH_X8,
                ("expected Lanes 0 to 7 with a maximum of 8, actual 0x%0h",
                 given))
  endfunction

  // Test has one threshold, which depends on its comparison mode. No test of
  // this design compares all Lanes together, so this check is never reached yet
  protected virtual function void judge_aggregate(word_t data);
    `AGENT_CHECK_RULE(PhySettingAggregateThresholdGiven,
                phy_setting_vif.given[SettingWordThreshold][31:16] === data[31:16],
                ("expected the threshold 0x%0h of all Lanes, actual 0x%0h",
                 data[31:16], phy_setting_vif.given[SettingWordThreshold][31:16]))
  endfunction
endclass
