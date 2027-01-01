// Some checkers ignore a training that was broken intentionally. They are
// enabled again once both sides have left that training, through RESET or with
// a link that is up. At the end of a run the checkers have to be enabled, and
// each one that applies to any training must have checked something after the
// last break, reset or power loss
class judging_watch extends uvm_component;
  message_spoiler spoiler;
  remote_link_status status;
  remote_power power;

  // Checks that a test requires in addition to those of any training
  string relied_on[$];

  // Checks that every training and the data after it evaluate
  localparam string ALWAYS[] = '{
      "training_order", "test_results", "patterns", "lane_codes",
      "parameters", "burst_rates", "driven_lanes", "forwarded_clock",
      "link_reports", "reversals"};

  // Checks that a link that is up evaluates, which a few tests don't reach
  localparam string WITH_LINK[] = '{"software_status", "to_remote",
                                    "from_remote"};
  bit has_link = 1;

  // After a break the run also ends with a Retrain
  int unsigned breaks_seen;
  training_end_checker training_ends;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] ACTIVE_CODE = 5;

  local virtual control_if control_vif;
  local int unsigned times_before[string];
  local realtime last_break;

  `uvm_component_utils(judging_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(spoiler.struck);
        message_spoiler::is_after_interruption = 0;
        note_break();
      end
      forever begin
        @(posedge control_vif.reset);
        note_break();
      end
      forever begin
        @(power.lost);
        note_break();
      end
      forever begin
        wait (spoiler.disturbs_training);
        await_way_out();
      end
    join
  endtask

  // Die that ends the training passes through RESET, and the other one
  // follows or is still in SBINIT, where the next training starts for both.
  // Until then each of them may be in the broken training. Another break
  // restarts this sequence
  local task await_way_out();
    bit has_left;
    bit has_remote_left;
    bit has_begun;
    training_state_e last_state = status.state;
    realtime break_seen = last_break;
    while (spoiler.disturbs_training) begin
      @(control_vif.link_state or status.state or last_break);
      if (last_break != break_seen) begin
        has_left = 0;
        has_remote_left = 0;
        has_begun = 0;
        break_seen = last_break;
      end
      if (control_vif.link_state === RESET_CODE) has_left = 1;
      if (status.state == StateReset) has_remote_left = 1;
      if (has_remote_left && (has_left || control_vif.link_state === SBINIT_CODE))
        note_way_out("RESET");
      else if (control_vif.link_state === ACTIVE_CODE && status.state == StateActive)
        note_way_out("a link that is up");
      else judge_start(last_state, has_begun);
      if (status.state == StateMbInitParam) has_begun = 1;
      last_state = status.state;
    end
  endtask

  // No other training may run with the checkers disabled. A training that broke
  // in SBINIT starts MBINIT after the break, but only once
  local function void judge_start(training_state_e last_state, bit has_begun);
    if (status.state == StateMbInitParam && last_state == StateSbInit &&
        (spoiler.state != StateSbInit || has_begun) ||
        status.state == StatePhyRetrain && last_state == StateActive)
      `uvm_error("training_is_checked", $sformatf(
          "expected the checks on in a training after the break at %0t, %s",
          last_break, "actual off"))
  endfunction

  local function void note_way_out(string way);
    spoiler.disturbs_training = 0;
    note_break();
    message_spoiler::is_after_interruption = 1;
    `uvm_info("checks_enabled_again", {"over ", way}, UVM_LOW)
  endfunction

  local function void note_break();
    breaks_seen++;
    last_break = $realtime;
    times_before = judging_log::times;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (spoiler.disturbs_training)
      `uvm_error("checks_enabled_at_end_of_test", $sformatf(
          "expected a training after the break at %0t, actual none",
          last_break))
    if (has_link && training_ends.may_fail_trainings)
      `uvm_error("success_checked_at_end",
                 "expected a last training that may not fail, actual none")
    if (has_link && breaks_seen > 0) judge("retrain_answers");
    foreach (ALWAYS[i]) judge(ALWAYS[i]);
    if (has_link) foreach (WITH_LINK[i]) judge(WITH_LINK[i]);
    foreach (relied_on[i]) judge(relied_on[i]);
  endfunction

  local function void judge(string checker_name);
    if (judging_log::times.exists(checker_name) &&
        (!times_before.exists(checker_name) ||
         judging_log::times[checker_name] > times_before[checker_name])) return;
    `uvm_error("checked_after_interruption", $sformatf(
        "expected %s to judge after the last break at %0t, actual never",
        checker_name, last_break))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    string line;
    super.report_phase(phase);
    foreach (judging_log::times[name])
      line = {line, $sformatf(" %s %0d/%0d", name, judging_log::times[name],
          judging_log::times[name] -
          (times_before.exists(name) ? times_before[name] : 0))};
    `uvm_info("tests_checked", $sformatf(
        "%0d breaks, in all and after the last one:%s", breaks_seen, line),
        UVM_LOW)
  endfunction
endclass
