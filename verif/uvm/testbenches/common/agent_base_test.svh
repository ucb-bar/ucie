// Base class of all tests with the time limit, the expected errors and the
// verdict of a run
virtual class agent_base_test extends uvm_test;

  // Only reached by a run that hangs. A slow PHY stays in RESET for long, and
  // the longest timeouts of a slow run occur several times
  localparam time TIME_LIMIT = 6ms;

  // Fault that violates a rule in every clock gives no new information after
  // this many errors
  localparam int unsigned ERRORS_MOST = 500;

  // Rule that an error test breaks, given as +expect=ID. The test passes
  // when the monitor reports it. With +expect=ID,ID one of the rules is enough.
  // Any other error fails the run, except for the rules in +tolerate=ID,ID. A
  // test without a fault may tolerate a known finding
  protected string expected_id;
  protected expected_error_catcher catcher;

  // Second run without the fault, given as +no_fault=NANOSECONDS. It shows
  // that only the fault breaks the rule. The run ends LATER after the time at
  // which the fault was caught. With 0 it runs to its regular end
  localparam realtime LATER = 50ns;

  // Fault in the pins is only noted once they have settled, which may be after
  // the report of a check that sampled them in the same time step
  localparam realtime STRIKE_IS_NOTED = 2ps;
  protected bit leaves_fault_out;
  local real caught_after;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string tolerated;
    super.build_phase(phase);
    uvm_top.set_timeout(TIME_LIMIT);
    set_report_max_quit_count(ERRORS_MOST);
    void'($value$plusargs("expect=%s", expected_id));
    void'($value$plusargs("tolerate=%s", tolerated));
    leaves_fault_out = $value$plusargs("no_fault=%f", caught_after) != 0;
    if (expected_id == "" && tolerated == "" && !leaves_fault_out) return;
    catcher = expected_error_catcher::type_id::create("injected_fault");
    uvm_split_string(expected_id, ",", catcher.expected_ids);
    uvm_split_string(tolerated, ",", catcher.tolerated_ids);
    uvm_report_cb::add(null, catcher);
  endfunction

  pure virtual task run_stimulus();

  virtual task run_phase(uvm_phase phase);
    phase.raise_objection(this, "stimulus");
    if (caught_after != 0) begin
      fork
        run_stimulus();
        begin
          #(caught_after * 1ns + LATER);
          note_early_end();
        end
      join_any
    end else if (expected_id == "") run_stimulus();
    else begin
      // Remote may not recover from the fault, so the run stops at once.
      // The end of the phase stops the stimulus
      fork
        run_stimulus();
        begin
          catcher.caught.wait_on();
          `uvm_info("caught_after", $sformatf("%0.3f", $realtime / 1ns),
                    UVM_LOW)
          #(STRIKE_IS_NOTED);
          note_early_end();
        end
        begin
          // Without its moment the fault gives no result, so the run ends
          // before the time limit. After that moment the limit is an error
          #(uvm_top.phase_timeout - LATER);
          if (was_injected()) wait (0);
          note_early_end();
        end
      join_any
    end
    phase.drop_objection(this, "stimulus");
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    situation_log::report(this);
  endfunction

  // Hook for an environment with rules for the end of a run
  protected virtual function void note_early_end();
  endfunction

  // Fault that waits for a certain moment may not have acted in this run
  protected virtual function bit was_injected();
    return 1;
  endfunction

  // If the fault didn't act, the run gives no result for the check
  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (expected_id == "" || catcher.caught.is_on()) return;
    if (was_injected())
      `uvm_error("not_caught", $sformatf("expected %s, actual none",
                                         expected_id))
    else `uvm_info("not_injected", {expected_id, " had nothing to catch"},
                   UVM_LOW)
  endfunction
endclass
