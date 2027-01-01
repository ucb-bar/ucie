// Software tunes the link through its registers instead of the hardware. It
// runs its own tests in each step, responds to the phases and sweeps of the
// remote, and ends each step itself or by the time limit that it set. The
// remote uses random delays, and the link has to come up at each rate and width
class software_tuning_test extends random_link_test;
  localparam int unsigned WATERMARK_PERCENT = 50;

  // Cycles for which a step lasts if the watermark ends it. With 0 the step
  // ends as soon as possible
  localparam int unsigned STEP_CLOCKS_MOST = 12000;
  localparam int unsigned AT_ONCE_PERCENT = 15;

  // Limit that software writes for the next training
  localparam int unsigned LIMIT_LEAST = 200000;
  localparam int unsigned LIMIT_MOST = 24'hFFFFFF;
  localparam int unsigned TRAININGS_AGAIN = 2;

  `uvm_component_utils(software_tuning_test)

  covergroup tunings with function sample(bit uses_watermark,
                                          data_rate_e rate);
    option.per_instance = 1;
    option.comment = "TRAIN-07 to TRAIN-11, software in charge of the tuning";
    ended_by: coverpoint uses_watermark;
    trained_to: coverpoint rate;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    tunings = new();
  endfunction

  // Seed selects the rate, and six consecutive seeds cover all of them
  protected virtual function void adjust_config();
    int unsigned rates = 32'(DataRate32Gt) - 32'(DataRate4Gt) + 1;
    data_rate_e rate = data_rate_e'($get_initial_random_seed() % rates +
                                    32'(DataRate4Gt));
    super.adjust_config();
    cfg.maximum_rate = rate;
    cfg.remote.maximum_rate = rate;
    cfg.remote.low_result_percent = PERCENT / 2;
  endfunction

  virtual task run_stimulus();
    software_tuner software = env.software;
    software.uses_watermark = happens(WATERMARK_PERCENT);
    control_vif.software_tunes = 1;
    control_vif.software_uses_watermark = software.uses_watermark;
    draw_watermark();
    software.is_running = 1;
    super.run_stimulus();
    judge_tuning();
    repeat (TRAININGS_AGAIN) begin
      int unsigned limit = $urandom_range(LIMIT_MOST, LIMIT_LEAST);
      env.remote.request_retrain();
      wait (env.remote.status.state == StatePhyRetrain);
      write_timers(limit, limit, control_vif.reset_minimum,
                   control_vif.linkerror_minimum);
      draw_watermark();
      bring_up_link();
      exchange_data();
      judge_tuning();
    end
  endtask

  local function void draw_watermark();
    int unsigned step_clocks = $urandom_range(STEP_CLOCKS_MOST);
    control_vif.software_watermark = control_vif.state_timeout - step_clocks;
    if (happens(AT_ONCE_PERCENT)) control_vif.software_watermark = '1;
  endfunction

  local function void judge_tuning();
    software_tuner software = env.software;
    tunings.sample(software.uses_watermark, env.remote.status.rate);
    if (control_vif.software_is_active !== 1)
      `uvm_error("software_choice", "expected software to tune, actual not")
    if (control_vif.software_has_overflow === 1)
      `uvm_error("results_held_until_read", "expected no lost result, actual overflow")

    // Each test has exactly one result, regardless of the remote's activity
    if (software.local_results != software.jobs_run)
      `uvm_error("result_for_each_job", $sformatf(
          "expected %0d results, actual %0d", software.jobs_run,
          software.local_results))
  endfunction
endclass
