// Commands without a matching request. Either the hardware or software tunes
// the link, and the inactive one sends commands regardless. The active one
// responds without a request, or ends the training of a link that is up. The
// register has a flag for this, "the last job or command was rejected", and
// otherwise such a command must have no effect. The link comes up as usual
class refused_command_test extends random_link_test;
  localparam int unsigned COMMANDS_IN_ACTIVE = 12;
  localparam int unsigned PAUSE_MOST = 400;
  localparam int unsigned CONTRADICTS_PERCENT = 50;

  // Spec defines no time. Only the design's logic evaluates the command
  localparam int unsigned LONGEST_LOOK = 8;

  typedef enum int {SoftwareCommandFinish, SoftwareCommandAbort, SoftwareCommandRepeat,
      SoftwareCommandFail, SoftwareCommandPhaseDone} software_command_e;
  typedef bit [SoftwareCommandPhaseDone:SoftwareCommandFinish] commands_t;

  local bit is_software;
  local int unsigned refusals;
  local int unsigned clocks_since[2] = '{default: '1};

  `uvm_component_utils(refused_command_test)

  covergroup commands with function sample(bit is_software, bit is_in_charge,
                                           commands_t given);
    option.per_instance = 1;
    option.comment = "TRAIN-09, TRAIN-12 and TRAIN-15, commands refused";
    by: coverpoint {is_software, is_in_charge} {
      bins side[] = {2'b00, 2'b10, 2'b11};
    }
    alone: coverpoint given {
      bins ends = {1 << SoftwareCommandFinish};
      bins drops = {1 << SoftwareCommandAbort};
      bins continues = {1 << SoftwareCommandRepeat};
      bins abandons_training = {1 << SoftwareCommandFail};
      bins sets_phase = {1 << SoftwareCommandPhaseDone};
      bins several = default;
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    commands = new();
  endfunction

  virtual task run_stimulus();
    fork
      watch_refusals();
    join_none

    // Tuner of the design reports completion permanently
    @(control_vif.cb);
    control_vif.cb.tuner_finish <= 1;
    train_with_refusals(.of_software(1));
    super.run_stimulus();
    end_of_commands();

    // Local Adapter causes this end
    env.training_ends.may_fail_trainings = 1;
    end_link();
    env.training_ends.may_fail_trainings = 0;
    hand_over_to_software();
    train_with_refusals(.of_software(0));
    bring_up_link();
    exchange_data();
    end_of_commands();
    command_in_active();
    exchange_data();
  endtask

  local task hand_over_to_software();
    @(control_vif.cb);
    control_vif.cb.tuner_finish <= 0;
    control_vif.cb.tuner_phase_done <= 0;
    control_vif.cb.tuner_calibration_done <= 0;
    control_vif.software_tunes = 1;
    env.software.contradicts_percent = CONTRADICTS_PERCENT;
    env.software.is_running = 1;
  endtask

  local bit is_commanding;

  // From the start of SBINIT, because the tuner is selected in RESET
  local task train_with_refusals(bit of_software);
    is_commanding = 1;
    fork
      begin
        wait (control_vif.link_state inside {[1:3]});
        while (is_commanding) begin
          give(of_software, draw_commands());
          repeat ($urandom_range(PAUSE_MOST)) @(control_vif.cb);
        end
      end
    join_none
  endtask

  local task end_of_commands();
    is_commanding = 0;
    repeat (PAUSE_MOST + LONGEST_LOOK) @(control_vif.cb);
  endtask

  local function commands_t draw_commands();
    if ($urandom_range(1)) return 1 << $urandom_range(SoftwareCommandPhaseDone);
    return $urandom_range(31, 1);
  endfunction

  // With the link up no phase, sweep or end of training is pending. The spec
  // doesn't require a pending step for a command that ends one
  local task command_in_active();
    repeat (COMMANDS_IN_ACTIVE) begin
      commands_t given = draw_commands();
      given[SoftwareCommandFinish] = 0;
      given[SoftwareCommandAbort] = 0;
      if (given == 0) given[SoftwareCommandPhaseDone] = 1;
      give(.of_software(1), .given(given));
      repeat ($urandom_range(PAUSE_MOST)) @(control_vif.cb);
    end
  endtask

  local task give(bit of_software, commands_t given);
    bit is_refused;
    commands.sample(of_software, of_software == control_vif.software_is_active,
                    given);
    @(control_vif.cb);
    drive(of_software, given);
    for (int unsigned i = 0; i < LONGEST_LOOK; i++) begin
      @(control_vif.cb);
      if (i == 0) drive(of_software, 0);
      is_refused |= of_software ? control_vif.cb.software_job_refused === 1 :
                                  control_vif.cb.tuner_refused === 1;
    end
    if (is_refused) refusals++;
    else
      `uvm_error("command_refused", $sformatf(
          "expected a refusal of 0b%05b given by %s, actual none", given,
          of_software ? "software" : "the tuner"))
  endtask

  local function void drive(bit of_software, commands_t given);
    if (given != 0) clocks_since[of_software] = 0;
    if (of_software) begin
      control_vif.cb.software_finish <= given[SoftwareCommandFinish];
      control_vif.cb.software_abort <= given[SoftwareCommandAbort];
      control_vif.cb.software_repeat <= given[SoftwareCommandRepeat];
      control_vif.cb.software_fail <= given[SoftwareCommandFail];
      control_vif.cb.software_phase_done <= given[SoftwareCommandPhaseDone];
    end else begin
      control_vif.cb.tuner_finish <= given[SoftwareCommandFinish];
      control_vif.cb.tuner_abort <= given[SoftwareCommandAbort];
      control_vif.cb.tuner_repeat <= given[SoftwareCommandRepeat];
      control_vif.cb.tuner_fail <= given[SoftwareCommandFail];
      control_vif.cb.tuner_phase_done <= given[SoftwareCommandPhaseDone];
    end
  endfunction

  // Software has to be able to rely on the flag. Commands to the active tuner
  // that contradict each other are refused as well
  local task watch_refusals();
    int unsigned contradictions_seen;
    bit is_answer_due;
    forever begin
      @(control_vif.cb);
      foreach (clocks_since[side])
        if (clocks_since[side] != '1) clocks_since[side]++;
      if (env.software.contradictions != contradictions_seen) begin
        contradictions_seen = env.software.contradictions;
        clocks_since[1] = 0;
        is_answer_due = 1;
      end
      if (control_vif.cb.software_job_refused === 1) is_answer_due = 0;
      if (is_answer_due && clocks_since[1] > LONGEST_LOOK) begin
        `uvm_error("contradictory_config_refused", $sformatf(
            "expected one of two commands refused in %0d clocks, actual none",
            LONGEST_LOOK))
        is_answer_due = 0;
      end
      if (control_vif.cb.software_job_refused === 1 &&
          clocks_since[1] > LONGEST_LOOK)
        `uvm_error("refused_without_cause",
                   "expected no refusal without a command of software")
    end
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("refusals_summary", $sformatf("%0d commands refused, %0d contradictions",
        refusals, env.software.contradictions), UVM_LOW)
  endfunction
endclass
