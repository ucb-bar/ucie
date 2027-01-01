typedef enum int {
  LinkConditionWidthShown,
  LinkConditionSpeedShown,
  LinkConditionTrainingShown,
  LinkConditionUnusedFeaturesClear,
  LinkConditionRetryErrorsClear,
  LinkConditionBandwidthChangeLogged,
  LinkConditionEndOfWorseLinkLogged,
  LinkConditionNoChangeWithoutCause
} link_condition_rule_e;

// Compares Link Status with the width, the speed and the training that the PHY
// shows. Features that this Adapter never negotiates have to read as 0
class link_condition_checker extends adapter_checker #(link_condition_rule_e);
  uvm_analysis_imp_bus #(register_bus_item, link_condition_checker) bus_imp;
  link_register_model model;
  virtual training_state_if training_state_vif;

  // Time since when RDI has been in Active with its present pins
  local realtime steady_since;
  local bit is_steady;
  local link_speed_s shown;

  // Width and speed of the last visit to Active, and whether software could
  // read them, which requires FDI in Active as well
  local link_speed_s earlier;
  local bit has_earlier;
  local bit earlier_was_seen;

  // Number of widths that the PHY had chosen on its own until then
  local int unsigned earlier_own;

  // Pins of RDI in the last two clocks
  local link_speed_s sampled;
  local link_speed_s sampled_before;
  local int unsigned sampled_own;
  local int unsigned sampled_own_before;
  local realtime sampled_at;
  local realtime sample_changed_at;

  // Same values at the start of the last reset, as the pins are undefined
  // during it
  local link_speed_s speed_at_reset;
  local int unsigned own_at_reset;
  local bit had_just_changed;

  // Link Status has fallen in this Retrain, so a later change isn't one of a
  // link that is up
  local bit has_ended;

  // PHY reverted its change in the same clock in which Link Status fell
  local bit is_taken_back;

  // FDI had already left Active when this Retrain began, so Link Status was 0
  // throughout
  local bit began_down;
  local int unsigned changes_while_down;

  // Last change, for messages
  protected link_speed_s changed_from;
  protected link_speed_s changed_to;

  // Number of clocks to watch FDI after RDI has returned, and the value for an
  // FDI that stays up longer
  localparam int WATCHED_CLOCKS = 4;
  localparam int STAYS_UP = 1000;

  // Number of Retrains that a reset of the controller ended, and of those with
  // a change too shortly before the reset to be certain
  int unsigned cut_by_reset;
  local int unsigned changed_in_race;
  protected int fdi_left_after;

  // Last Retrain changed the link, and no earlier change was logged
  protected bit is_only_change;
  protected bit was_cut_retrain;
  protected logic [3:0] cut_state;
  protected bit was_repair;
  protected bit hit_target;
  protected logic [3:0] fdi_at_change;
  local int unsigned restarts;

  // End of a link that was never in Active with its new width or speed
  protected logged_event link_end;
  protected logged_event bandwidth_change;

  local timed_condition trains;
  local timed_condition rests;

  // Width at the end of the training from Reset
  local logic [2:0] start_width;

  typedef enum int {WidthUnchanged, WidthFewerLanes, WidthMoreLanes, WidthAllLanesBack} width_e;
  typedef enum int {WorseNone, WorseSpeed, WorseWidth, WorseSpeedAndWidth} worse_e;
  typedef enum int {ChooserPhy, ChooserSoftware} chooser_e;

  covergroup changes with function sample(bit is_slower, width_e lanes);
    option.per_instance = 1;
    option.comment = "Link Status, what a Retrain did to width and speed";
    slower: coverpoint is_slower;
    widths: coverpoint lanes;
    both: cross slower, widths;
  endgroup

  // What got worse, and when FDI left for LinkReset, Disabled or LinkError
  covergroup worse_links with function sample(int clocks, worse_e what);
    option.per_instance = 1;
    option.comment = "Link Status, a worse link and how soon FDI is down";
    leaves: coverpoint clocks {
      bins with_rdi = {[-1000:0]};
      bins after[] = {[1:3]};
      bins stays = {STAYS_UP};
    }
    worse: coverpoint what { ignore_bins none = {WorseNone}; }
    both: cross leaves, worse;
  endgroup

  // Retrain that ends with the link, by the state in which it ends and by the
  // interface that left first
  covergroup cut_retrains with function sample(logic [3:0] state, bit by_fdi,
                                               worse_e what);
    option.per_instance = 1;
    option.comment = "Link Status, a worse link that never was in Active";
    states: coverpoint state {
      bins each[] = {StatusLinkReset, StatusDisabled, StatusLinkError};
      bins by_reset = {StatusReset};
    }
    first: coverpoint by_fdi;
    worse: coverpoint what;
    each_way: cross states, worse;
    each_side: cross first, worse;
  endgroup

  // If Busy is set while the PHY has chosen a width on its own, the request of
  // software came too late for this Retrain. If Busy isn't set and the width
  // was requested, the request came from the remote or the PHY has already
  // completed it
  covergroup repairs with function sample(chooser_e chooser, bit is_slower,
                                          bit is_cut, bit is_busy);
    option.per_instance = 1;
    option.comment = "a width requested by software, or chosen by the PHY";
    who: coverpoint chooser;
    slower: coverpoint is_slower;
    ends: coverpoint is_cut;
    busy: coverpoint is_busy;
    each_way: cross who, slower, ends;
    each_request: cross who, busy;
  endgroup

  // The lower speed is the target speed of software. The target applies to a
  // training from Reset, so the PHY chose this speed on its own
  covergroup targets with function sample(bit is_target);
    option.per_instance = 1;
    option.comment = "a lower speed against the Target Link Speed";
    lands: coverpoint is_target;
  endgroup

  // Reason for which the link still counts as training after the PHY has
  // finished or failed
  covergroup training_reads with function sample(
      main_state_e phy, logic [3:0] rdi, logic [3:0] fdi);
    option.per_instance = 1;
    option.comment = "Link Status, reads of the training bit";
    state: coverpoint phy;
    waits_for_rdi: coverpoint rdi == StatusRetrain;
    waits_for_fdi: coverpoint fdi == StatusRetrain && rdi != StatusRetrain;
    after_training: coverpoint {phy, rdi, fdi} {
      bins fdi_is_last = {{MainStateActive, StatusActive, StatusRetrain}};
      bins rdi_after_failure = {{MainStateTrainError, StatusRetrain,
                                 StatusRetrain}};
    }
  endgroup

  covergroup conditions with function sample(link_speed_s link);
    option.per_instance = 1;
    option.comment = "Link Status, width and speed of a link that is up";
    widths: coverpoint link.width { bins each[] = {[0:2]}; }
    speeds: coverpoint link.mode { bins each[] = {[0:5]}; }
  endgroup

  `uvm_component_utils(link_condition_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    trains = timed_condition::type_id::create("trains");
    rests = timed_condition::type_id::create("rests");
    bandwidth_change = logged_event::type_id::create("bandwidth_change");
    conditions = new();
    training_reads = new();
    link_end = logged_event::type_id::create("link_end");
    changes = new();
    worse_links = new();
    cut_retrains = new();
    repairs = new();
    targets = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual training_state_if)::get(
            this, "", "training_states", training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
  endfunction

  virtual function string rule_name(link_condition_rule_e rule);
    return rule.name();
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      forever begin
        follow_training();
        @(training_state_vif.state);
      end
      forever begin
        @(posedge training_state_vif.clock);
        sampled_before = sampled;
        sampled = training_state_vif.speed;
        if (sampled != sampled_before) sample_changed_at = $realtime;
        sampled_own_before = sampled_own;
        sampled_own = training_state_vif.own_widths;
        sampled_at = $realtime;
      end
      forever begin
        @(posedge training_state_vif.reset);
        speed_at_reset = sampled;
        own_at_reset = sampled_own;
        had_just_changed = sample_changed_at + race_time() > $realtime;
      end
    join
  endtask

  // Retrain has ended once RDI and FDI have both left it. The PHY has
  // finished or failed before that
  local function void follow_training();
    bit phy_trains = training_state_vif.state inside {
        MainStateSbInit, MainStateMbInit, MainStateMbTrain, MainStateLinkInit, MainStatePhyRetrain};
    bit retrains = StatusRetrain inside {link.rdi, link.fdi};
    trains.set(phy_trains || retrains);
    rests.set(!phy_trains && !retrains);
  endfunction

  // Pins one clock earlier
  local function link_speed_s speed_before();
    return sampled_at == $realtime ? sampled_before : sampled;
  endfunction

  local function int unsigned own_before();
    return sampled_at == $realtime ? sampled_own_before : sampled_own;
  endfunction

  virtual function void restart();
    bandwidth_change.settling_time = cfg.reaction_time();
    link_end.settling_time = cfg.reaction_time();
    if (link.registers_survived) outlast_reset();
    else begin
      bandwidth_change.restart();
      link_end.restart();
    end
    restarts++;
    is_steady = 0;
    has_earlier = 0;
    has_ended = 0;
    began_down = 0;
  endfunction

  // Bit shows that "UCIe autonomously changed" the link, and a reset of the
  // controller doesn't revert a change. A change that a Retrain had already
  // made counts like one before any other end of the link
  local function void outlast_reset();
    bit is_cut = has_earlier && !is_steady && !has_ended;
    void'(bandwidth_change.outlast_reset(link.reset_began, race_time()));
    void'(link_end.outlast_reset(link.reset_began, race_time()));
    if (!is_cut) return;
    if (had_just_changed) begin
      changed_in_race++;
      bandwidth_change.note_possible_cause();
      return;
    end
    cut_by_reset++;
    end_with(StatusReset, 0, speed_at_reset, own_at_reset);
  endfunction

  local function realtime race_time();
    return adapter_env_config::RESET_RACE_CLOCKS * cfg.clock_period;
  endfunction

  // Neither bit is sticky, so the link reset by software holds them at 0
  virtual function void note_register_event(adapter_register_event item);
    if (item.settings.link_reset == item.past_settings.link_reset) return;
    if (item.settings.link_reset) begin
      bandwidth_change.hold_at_0();
      link_end.hold_at_0();
    end else begin
      bandwidth_change.let_go(race_time());
      link_end.let_go(race_time());
    end
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    follow_training();
    if (is_steady && !is_link_down(link.fdi)) earlier_was_seen = 1;
    if (!is_going_down() || is_link_down(from)) return;
    if (is_steady) note_end();
    else if (link.rdi == StatusRetrain) end_retrain(link.fdi, 1);
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    follow_training();
    is_steady = is_active(link.rdi);
    if (link.rdi == StatusRetrain) began_down = is_link_down(link.fdi);
    if (from == StatusRetrain && is_link_down(link.rdi))
      end_retrain(link.rdi, 0);
    if (is_steady) begin
      steady_since = $realtime;
      shown = speed_of(item.now);
      if (!has_earlier) start_width = shown.width;
      else if (from == StatusRetrain && !has_ended)
        judge_later(earlier, earlier_was_seen,
                    training_state_vif.own_widths != earlier_own);
      earlier = shown;
      earlier_own = training_state_vif.own_widths;
      has_earlier = 1;
      earlier_was_seen = !is_link_down(link.fdi);
    end
    if (from == StatusRetrain) has_ended = 0;
    if (is_link_down(link.rdi)) has_earlier = 0;
  endfunction

  // Link Status falls as soon as RDI or FDI leaves. The pins from the time
  // while the link was up count. A change in the same clock as the fall may
  // count or not
  local function void end_retrain(logic [3:0] state, bit by_fdi);
    link_speed_s last = speed_before();
    if (!has_earlier || has_ended) return;
    is_taken_back = is_worse(earlier, last) &&
                    !is_worse(earlier, training_state_vif.speed);
    end_with(state, by_fdi, last, own_before());
    is_taken_back = 0;
    if (training_state_vif.speed != last) bandwidth_change.note_possible_cause();
  endfunction

  local function void end_with(logic [3:0] state, bit by_fdi,
                               link_speed_s last, int unsigned own);
    has_ended = 1;
    was_cut_retrain = 1;
    cut_state = state;
    fdi_at_change = link.fdi;
    fdi_left_after = 0;
    cut_retrains.sample(state, by_fdi, find_worse(earlier, last));
    judge_change(earlier, last, earlier_was_seen, own != earlier_own);
  endfunction

  local function logic [WANTED_BITS-1:0] wanted_now();
    return model.link_control.get_mirrored_value() >> WANTED_LSB;
  endfunction

  local function width_e compare_width(link_speed_s was, link_speed_s is_now);
    if (is_now.width == was.width) return WidthUnchanged;
    if (is_now.width == start_width) return WidthAllLanesBack;
    return is_now.width > was.width ? WidthMoreLanes : WidthFewerLanes;
  endfunction

  local function bit is_worse(link_speed_s was, link_speed_s is_now);
    return find_worse(was, is_now) != WorseNone;
  endfunction

  local function worse_e find_worse(link_speed_s was, link_speed_s is_now);
    bit is_narrower = is_now.width < was.width;
    if (is_now.mode < was.mode) return is_narrower ? WorseSpeedAndWidth : WorseSpeed;
    return is_narrower ? WorseWidth : WorseNone;
  endfunction

  // Event of FDI is reported after the event of RDI in the same clock
  local function void judge_later(link_speed_s was, bit was_seen,
                                  bit is_own_width);
    link_speed_s is_now = shown;
    fork
      begin
        int unsigned restarts_then = restarts;
        worse_e worse = find_worse(was, is_now);
        #0;
        was_cut_retrain = 0;
        fdi_at_change = link.fdi;
        fdi_left_after = is_going_down() ? 0 : STAYS_UP;
        judge_change(was, is_now, was_seen, is_own_width);
        #((WATCHED_CLOCKS + 0.5) * cfg.clock_period);
        if (restarts == restarts_then)
          worse_links.sample(fdi_left_after, worse);
      end
    join_none
  endfunction

  local function void note_end();
    real clocks = ($realtime - steady_since) / cfg.clock_period;
    if (fdi_left_after == STAYS_UP && clocks < WATCHED_CLOCKS + 0.5)
      fdi_left_after = $rtoi(clocks + 0.5);
  endfunction

  // "UCIe autonomously changed the Link width or speed to correct Link
  // reliability related issues". So a Retrain counts if it leaves the link with
  // another width or a lower speed, even if the link then ends. The width of
  // the training from Reset doesn't count, and neither does a width that
  // software requested with a repair, on this die or the remote. A lower speed
  // is never requested
  //
  // Width and speed have "meaning only when Link status" shows the link up, so
  // a Retrain changes nothing if FDI was down
  local function void judge_change(link_speed_s was, link_speed_s is_now,
                                   bit was_seen, bit is_own_width);
    bit is_slower = is_now.mode < was.mode;
    width_e lanes = compare_width(was, is_now);
    chooser_e chooser = is_own_width ? ChooserPhy : ChooserSoftware;
    changes.sample(is_slower, lanes);
    if (lanes == WidthFewerLanes) begin
      repairs.sample(chooser, is_slower, was_cut_retrain,
                     training_state_vif.link_test_is_busy);
      if (!is_slower && was_seen) note_narrower_link();
    end
    `uvm_info("retrained", $sformatf("slower 0b%0b, %s %s%s", is_slower,
                                     lanes.name(), chooser.name(),
                                     was_cut_retrain ? ", ended" : ""),
              UVM_LOW)
    is_only_change = 0;
    was_repair = 0;
    if (!is_slower && lanes inside {WidthUnchanged, WidthAllLanesBack}) return;

    // Link that was down before the Retrain has already logged its end, and
    // software may have cleared the bit since
    if (was_seen && !began_down && fdi_left_after == 0) link_end.note_cause();
    changed_from = was;
    changed_to = is_now;
    is_only_change = !bandwidth_change.is_owed();
    hit_target = is_slower && is_now.mode == wanted_now();
    if (is_slower) targets.sample(hit_target);
    if (began_down) begin
      changes_while_down++;
      is_only_change = 0;
    end
    if (!was_seen || began_down) return;
    if (is_taken_back) begin
      bandwidth_change.note_possible_cause();
      situation_log::note("change_taken_back_as_link_fell");
    end else if (is_slower || is_own_width) bandwidth_change.note_cause();
    else was_repair = 1;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (cut_by_reset != 0 || changed_in_race != 0)
      `uvm_info("cut_by_reset", $sformatf(
          "%0d Retrains, and %0d more left open", cut_by_reset,
          changed_in_race), UVM_LOW)
    if (changes_while_down != 0)
      `uvm_info("changed_while_down", $sformatf("%0d times",
                                                changes_while_down), UVM_LOW)
  endfunction

  protected virtual function void note_narrower_link();
  endfunction

  protected function bit waits_for_fdi(register_bus_item item);
    return link.fdi == StatusRetrain && is_active(link.rdi) &&
           training_state_vif.state == MainStateActive &&
           trains.began_before(item.start_time - cfg.reaction_time());
  endfunction

  local function bit is_going_down();
    return link.fdi inside {StatusLinkReset, StatusDisabled,
                            StatusLinkError};
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    if (register == null || item.is_denied !== 0) return;
    if (item.is_write) begin
      if (register == model.link_status && item.byte_enable[2] &&
          item.data[BANDWIDTH_CHANGED]) bandwidth_change.clear(item.start_time);
      if (register == model.link_status && item.byte_enable[2] &&
          item.data[LINK_STATUS_CHANGED]) link_end.clear(item.start_time);
      return;
    end
    if (register == model.link_status) judge_link_status(item);
    if (register == model.correctable_status)
      `AGENT_CHECK_RULE(LinkConditionRetryErrorsClear, (item.data & RETRY_ERROR_BITS) === 0,
                  ("expected no error of Retry or of the parity bytes, %s",
                   $sformatf("actual 0x%0h", item.data)))
  endfunction

  // Width, speed and the features "have meaning only when Link status shows
  // Link is up"
  protected function bit is_up(register_bus_item item);
    return is_steady && steady_since < item.start_time - cfg.reaction_time() &&
           !is_link_down(link.fdi) && item.data[LINK_IS_UP] === 1;
  endfunction

  // In a Retrain that has already changed the link the bit may be set early
  protected function bit may_judge_no_change();
    return bandwidth_change.must_be_clear() &&
           (is_steady || !has_earlier || sampled == earlier);
  endfunction

  // Registers may show a cause shortly before the pins do
  local function void judge_no_change(register_bus_item item);
    int unsigned causes = bandwidth_change.causes;
    fork
      begin
        #(bandwidth_change.settling_time);
        if (bandwidth_change.causes == causes)
          `AGENT_CHECK_RULE(LinkConditionNoChangeWithoutCause,
                      item.data[BANDWIDTH_CHANGED] === 0,
                      ("expected no change of width or speed, actual 0x%0h",
                       item.data))
      end
    join_none
  endfunction

  local function void judge_link_status(register_bus_item item);
    realtime settled = item.start_time - cfg.reaction_time();
    if (is_up(item)) begin
      conditions.sample(shown);
      `AGENT_CHECK_RULE(LinkConditionWidthShown,
                  item.data[STATUS_WIDTH_LSB +: STATUS_WIDTH_BITS] ===
                  shown.width,
                  ("expected the width %0d, actual 0x%0h", shown.width,
                   item.data))
      `AGENT_CHECK_RULE(LinkConditionSpeedShown,
                  item.data[STATUS_SPEED_LSB +: STATUS_SPEED_BITS] ===
                  shown.mode,
                  ("expected the speed %0d, actual 0x%0h", shown.mode,
                   item.data))
      `AGENT_CHECK_RULE(LinkConditionUnusedFeaturesClear,
                  (item.data & UNUSED_FEATURE_BITS) === 0,
                  ("expected one protocol and the usual sideband, actual 0x%0h",
                   item.data))
    end
    if (trains.began_before(settled) || rests.began_before(settled)) begin
      training_reads.sample(training_state_vif.state, link.rdi, link.fdi);
      if (training_state_vif.state == MainStateTrainError && link.rdi == StatusRetrain)
        situation_log::note("read_in_failure_with_rdi_in_retrain");
      `AGENT_CHECK_RULE(LinkConditionTrainingShown, item.data[LINK_TRAINS] === trains.holds(),
                  ("expected bit %0d as 0b%0b in %s, actual 0x%0h", LINK_TRAINS,
                   trains.holds(), training_state_vif.state.name(), item.data))
    end
    if (link_end.must_be_set(item.start_time))
      `AGENT_CHECK_RULE(LinkConditionEndOfWorseLinkLogged,
                  item.data[LINK_STATUS_CHANGED] === 1,
                  ("expected bit %0d set after a change from %p to %p, %s",
                   LINK_STATUS_CHANGED, changed_from, changed_to,
                   $sformatf("actual 0x%0h", item.data)))
    if (bandwidth_change.must_be_set(item.start_time))
      `AGENT_CHECK_RULE(LinkConditionBandwidthChangeLogged, item.data[BANDWIDTH_CHANGED] === 1,
                  ("expected a change from %p to %p logged, actual 0x%0h",
                   changed_from, changed_to, item.data))
    else if (may_judge_no_change()) judge_no_change(item);
    if (item.data[BANDWIDTH_CHANGED] === 0)
      bandwidth_change.note_read_of_0(item.start_time);
  endfunction
endclass
