// Tuner that requests a local test in each step that has one. Without a tuner
// such a step ends immediately, and local tests occur only in REPAIRMB and
// LINKSPEED
class tuner_driver extends uvm_component;
  bit runs_tests;

  // Requests a sweep of one step instead of a point test
  bit sweeps;

  int unsigned tests_run;

  virtual control_if control_vif;

  `uvm_component_utils(tuner_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "the pins of the tuner are missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      logic [4:0] step;
      if (!runs_tests || control_vif.cb.tuner_waits_for_job !== 1) begin
        @(control_vif.cb);
        continue;
      end

      // One step may directly follow another. A step ends if no test is
      // requested in its first cycles
      step = control_vif.cb.tuner_step;
      fork
        begin
          fork
            run_test(step);
            wait_for_step_after(step);
          join_any
          disable fork;
        end
      join
      go_idle();
    end
  endtask

  // Design accepts the job when it is ready, and the step continues until
  // the tuner reports that it is done
  local task run_test(logic [4:0] step);
    bit [15:0] edges = 16'($urandom());
    control_vif.cb.tuner_finish <= 0;
    control_vif.cb.tuner_job_valid <= 1;
    control_vif.cb.tuner_job_is_sweep <= sweeps;
    control_vif.cb.tuner_job_step <= step;
    control_vif.tuner_left_edge <= edges[7:0];
    control_vif.tuner_right_edge <= edges[15:8];
    do @(control_vif.cb); while (control_vif.cb.tuner_job_ready !== 1);
    control_vif.cb.tuner_job_valid <= 0;
    do @(control_vif.cb); while (control_vif.cb.tuner_result_valid !== 1);
    tests_run++;
    control_vif.cb.tuner_finish <= 1;
    wait (0);
  endtask

  local task wait_for_step_after(logic [4:0] step);
    do @(control_vif.cb);
    while (control_vif.cb.tuner_step === step && control_vif.cb.reset === 0);
  endtask

  // Same behavior as the design's default tuner, which a step without a test
  // requires
  local function void go_idle();
    control_vif.cb.tuner_job_valid <= 0;
    control_vif.cb.tuner_finish <= 1;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("tuner_summary", $sformatf("%0d tests of this side run", tests_run),
              UVM_LOW)
  endfunction
endclass
