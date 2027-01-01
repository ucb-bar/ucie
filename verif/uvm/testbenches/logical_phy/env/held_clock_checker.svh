// Design holds the forwarded clock low in LINKINIT, unless the remote
// requested a free-running one, and in REPAIR and PHYRETRAIN for each remote,
// from the design's first message of these two states until their end. Before
// that message the remote can't send anything. A free-running clock restarts
// only in RXCLKCAL. The other phase follows from the rule on the two phases.
// LINKINIT ends for the design when RDI enters Active, one message before the
// remote
class held_clock_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_state #(training_state_e, held_clock_checker) state_imp;
  uvm_analysis_imp_packet #(sideband_packet, held_clock_checker) packet_imp;
  uvm_analysis_imp_event #(layer_event, held_clock_checker) event_imp;

  remote_link_status status;

  // Between the patterns of a training the clock is also low. It may be high
  // during the idle time of a burst, as in Active, but no such idle time lasts
  // this long
  localparam realtime HIGH_IDLE_MOST = 100ns;
  local realtime high_since;
  local bit is_high;

  // Design enters LINKINIT with the same responses as the remote, a few
  // cycles apart
  localparam realtime ENTRY_TIME = 100ns;

  // Software may program a postamble that exceeds the design's first message,
  // and a clock that has to stop completes it. With the postamble of the spec
  // the clock is already low at that time, and no tolerance applies
  phy_model_config phy;
  forwarded_clock_checker clock;
  local virtual control_if control_vif;
  local realtime entered_at;
  local bit ran_free;
  local int unsigned postamble;
  local realtime pending_until;

  local bit is_held;
  local bit is_reported;
  local realtime held_from;
  int unsigned holds_judged;

  `uvm_component_utils(held_clock_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    state_imp = new("state_imp", this);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.link_state or control_vif.training_step);
      entered_at = $realtime;
      ran_free = clock.may_run_free();
    end
  endtask

  local function void hold(realtime entry_time);
    is_held = 1;
    is_reported = 0;
    held_from = $realtime + entry_time;
    judging_log::note(get_name());
    holds_judged++;
  endfunction

  virtual function void write_state(training_state_e t);
    if (t == StateLinkInit && !status.local_parameters.requests_running_clock)
      hold(ENTRY_TIME);
    else if (!(t inside {StatePhyRetrain, StateMbTrainRepair})) is_held = 0;
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventStatusChanged && t.now.pl_state_sts == StatusActive)
      is_held = 0;
  endfunction

  // Design enters PHYRETRAIN with its own request, possibly before the
  // remote does. The design's first request of REPAIR shows that it is in that
  // state
  virtual function void write_packet(sideband_packet t);
    if (t.direction == SidebandDirectionToRemote && !t.is_clock_pattern &&
        t.message inside {SidebandMsgPhyRetrainRetrainStartReq,
                          SidebandMsgMbTrainRepairInitReq}) hold(0);
  endfunction

  virtual function void write(mainband_slice t);
    foreach (t.levels[ui])
      if (t.levels[ui].valid && t.drives.valid)
        note_burst(t.start + (ui + 1) * t.unit_interval(), t.unit_interval());
    if (!t.drives.clock) is_high = 0;
    else if (is_held && t.start >= held_from) judge_hold(t);
    else judge_training(t);
  endfunction

  local function void judge_hold(mainband_slice t);
    foreach (t.levels[ui])
      if (t.levels[ui].clock_p &&
          t.start + (ui + 0.5) * t.unit_interval() > allowed_until(t))
        complain();
  endfunction

  local function void note_burst(realtime last_high, realtime unit_interval);
    postamble = clock.postamble_ui();
    pending_until = last_high + (GROUP_UI / 2 + postamble) * unit_interval;
  endfunction

  local function realtime allowed_until(mainband_slice t);
    realtime free_until =
        entered_at +
        (phy.words_sent_most + 1) * WORD_UI * t.unit_interval() +
        clock_end_checker::longest_run(postamble, t.unit_interval());
    if (control_vif.postamble_words == 0) return 0;
    return ran_free && free_until > pending_until ? free_until : pending_until;
  endfunction

  local function void judge_training(mainband_slice t);
    if (!(status.state inside {[StateMbInitRepairVal:StateMbTrainRepair]})) begin
      is_high = 0;
      return;
    end
    foreach (t.levels[ui]) begin
      realtime now = t.start + ui * t.unit_interval();
      if (t.levels[ui].clock_p && !is_high) high_since = now;
      is_high = t.levels[ui].clock_p;
      if (is_high && now - high_since > HIGH_IDLE_MOST) complain();
      if (!is_high) is_reported = 0;
    end
  endfunction

  local function void complain();
    if (is_reported) return;
    is_reported = 1;
    `uvm_error("clock_held_low", $sformatf(
        "expected TCKP low with the remote in %s, actual high",
        status.state.name()))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("constant_clock_lane", $sformatf("%0d times checked", holds_judged),
              UVM_LOW)
  endfunction
endclass
