// Result of a run for the script that started it. The options list the
// errors in which a run has to end, and the known limit that a run without a
// fault may show. Any other error fails the run.
//
//   +expect=ID,ID       the injected fault has to break one of these rules
//   +expect_all=ID,ID   it has to break all of them
//   +tolerate=ID,ID     what the same fault may break as well
//   +no_fault=NS        the same run without its fault, up to this time
//   +known_limit=NAME   the run has to end in +limit_errors, in no others, and
//                       with +limit_may_stay_away it may also pass
//   +limit_errors=IDS   with a / between two sets if either is allowed
class run_outcome extends uvm_report_catcher;
  localparam string   CLOCK_STOPS = "clock_stops_for_phase_write";
  localparam realtime LATER       = 50ns;

  // Set by the injector, which isn't part of the environment
  static bit fault_is_in;

  static local run_outcome the_one;

  protected string      expected[$];
  protected string      tolerated[$];
  protected string      limit_sets[$];
  protected string      limit_ids[$];
  protected string      limit;
  protected bit         needs_all;
  protected bit         may_stay_away;
  protected bit         leaves_fault_out;
  protected bit         is_fault_run;
  protected bit         is_caught;
  protected bit         is_over;
  protected real        caught_after;
  protected int         demoted;
  protected int         strange_messages;
  protected bit         seen[string];
  protected string      not_judged;
  protected uvm_event   caught;

  `uvm_object_utils(run_outcome)

  function new(string name = "run_outcome");
    super.new(name);
    caught = new("caught");
  endfunction

  static function run_outcome get();
    if (the_one == null) begin
      the_one = new();
      the_one.read_settings();
      uvm_report_cb::add(null, the_one);
    end
    return the_one;
  endfunction

  local function void read_settings();
    string names;
    needs_all = $value$plusargs("expect_all=%s", names) != 0;
    if (needs_all || $value$plusargs("expect=%s", names))
      uvm_split_string(names, ",", expected);
    is_fault_run = expected.size() > 0;
    if ($value$plusargs("tolerate=%s", names))
      uvm_split_string(names, ",", tolerated);
    leaves_fault_out = $value$plusargs("no_fault=%f", caught_after) != 0;
    void'($value$plusargs("known_limit=%s", limit));
    may_stay_away = $test$plusargs("limit_may_stay_away");
    if ($value$plusargs("limit_errors=%s", names))
      uvm_split_string(names, "/", limit_sets);
    foreach (limit_sets[i]) begin
      string ids[$];
      uvm_split_string(limit_sets[i], ",", ids);
      foreach (ids[j]) limit_ids.push_back(ids[j]);
    end
  endfunction

  virtual function action_e catch();
    string id = get_id();

    // Early end leaves the main phase while objections are still raised
    if (is_over && id == "OBJTN_CLEAR") return demote("ended_early");

    // Time limit of a run is fatal, and a fault may be intended to reach it
    if (get_severity() != UVM_ERROR &&
        !(get_severity() == UVM_FATAL && id inside {expected})) return THROW;
    if (is_over) return demote("after_the_end");

    // Report before the fault has another cause
    if (id inside {expected} &&
        (fault_is_in || !$test$plusargs("FAULT="))) begin
      seen[id] = 1;
      if (!needs_all || seen.num() == expected.size()) begin
        is_caught = 1;
        is_over   = 1;
        caught.trigger();
      end
      return demote("expected_error");
    end
    if (id inside {tolerated}) return demote("expected_error");
    if (is_fault_run) return THROW;

    // Without its fault, a run may still end in the limit of its list entry
    if (leaves_fault_out && !(id inside {limit_ids})) return THROW;

    // Ideal PHY held back the end of a pattern, or the test missed its
    // case. Neither is a result about the design
    if (id inside {"model_kept_ui", "nothing_judged"}) begin
      not_judged = id;
      return demote("expected_error");
    end
    if (id inside {limit_ids}) begin
      if (!known_limit_messages::fits(limit, id, get_message())) return THROW;
      seen[id] = 1;
      return demote("expected_error");
    end
    return THROW;
  endfunction

  local function action_e demote(string new_id);
    set_severity(UVM_INFO);
    set_message({get_id(), ": ", get_message()});
    set_id(new_id);
    demoted++;
    return THROW;
  endfunction

  static function int errors_so_far();
    uvm_report_server server = uvm_report_server::get_server();
    return server.get_severity_count(UVM_ERROR) +
           server.get_severity_count(UVM_FATAL) + get().demoted;
  endfunction

  // Returns once the run has shown its expected error. The two dies may never
  // recover from the fault, so the test ends at that point
  task wait_for_early_end();
    if (is_fault_run) begin
      caught.wait_on();
      `uvm_info("caught_after", $sformatf("%0.3f", $realtime / 1ns), UVM_LOW)
    end else if (leaves_fault_out && caught_after != 0) begin
      #(caught_after * 1ns + LATER);
      is_over = 1;
    end else wait (0);
  endtask

  function bit ended_early();
    return is_over;
  endfunction

  // Empty text means that no clock stopped during the run
  function void judge(string clock_stops);
    if (is_fault_run) judge_fault();
    else if (leaves_fault_out) return;
    else if (not_judged != "") `uvm_info("not_judged", not_judged, UVM_LOW)
    else if (limit == CLOCK_STOPS) begin
      if (clock_stops == "") `uvm_error("limit_stayed_away", $sformatf(
        "expected %s, actual none", limit))
      else `uvm_info("known_limit", {limit, clock_stops}, UVM_LOW)
    end else if (limit != "") judge_limit(clock_stops);
    else if (clock_stops != "") `uvm_error("clock_stopped", $sformatf(
      "expected a clock that runs or a listed limit, actual%s", clock_stops))
  endfunction

  local function void judge_fault();
    string wanted = needs_all ? "all of" : "one of";
    if (is_caught) return;
    if (fault_is_in || !$test$plusargs("FAULT="))
      `uvm_error("not_caught", $sformatf("expected %s %p, actual %p", wanted,
                                         expected, seen))
    else `uvm_info("not_injected", $sformatf("%p had nothing to catch",
                                             expected), UVM_LOW)
  endfunction

  // Stop of the clock is a separate limit and may appear together with this
  // one
  local function void judge_limit(string clock_stops);
    foreach (limit_sets[i]) begin
      string ids[$];
      bit    is_complete = 1;
      uvm_split_string(limit_sets[i], ",", ids);
      foreach (ids[j]) if (!seen.exists(ids[j])) is_complete = 0;
      if (is_complete && ids.size() == seen.num()) begin
        `uvm_info("known_limit", {limit, clock_stops}, UVM_LOW)
        return;
      end
    end
    if (may_stay_away && seen.num() == 0)
      `uvm_info("known_limit", {limit, ", not met by this seed",
                                clock_stops}, UVM_LOW)
    else `uvm_error("limit_stayed_away", $sformatf(
      "expected the errors %p of %s, actual %p", limit_sets, limit, seen))
  endfunction
endclass
