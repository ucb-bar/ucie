// Guarantees of the LTSM to MBInitSM. link_training_sm asserts them and mbinit
// assumes them. `rst` is the substate reset, held through RESET, so each
// training is one MBINIT run.

module ltsm_to_mbinit_props #(
  parameter bit LTSM_IS_DUT = 1'b1,
  parameter int SETTINGS_WIDTH = 16
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic loc_valid,
  input logic [SETTINGS_WIDTH-1:0] local_param_bits,
  input logic [2:0] width_code,

  // Advertised rate and SFES, separate from the packed settings
  input logic [3:0] loc_rate,
  input logic loc_sfes,
  input logic pause_after_param,
  input logic pause_resume,

  // MBINIT in REPAIRCLK, when the local clock is requested on the receiver, and
  // whether the PHY has switched to the requested clock
  input logic in_repairclk,
  input logic clk_settled
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Set once a run has started, and once it has stopped
  logic start_seen, stop_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      start_seen <= 1'b0;
      stop_seen <= 1'b0;
    end else begin
      if (start) start_seen <= 1'b1;
      if (start_seen && !start) stop_seen <= 1'b1;
    end
  end

  // MBINIT runs once per training, and the LTSM may stop it at any time
  property p_runs_once_per_training;
    stop_seen |-> !start;
  endproperty

  // LTSM loads the settings that it advertises as MBINIT starts, and they
  // and the width are stable from then until reset
  property p_settings_stable_during_run;
    start_seen |-> $stable({loc_valid, local_param_bits, width_code});
  endproperty

  // Settings are valid at the start of MBINIT, as PARAM's request carries
  // them
  property p_settings_valid_at_start;
    start |-> loc_valid;
  endproperty

  // Within scope the rate is at most 32 GT/s and Management Transport is
  // not advertised, and the Target Link Width is x16 or x8
  property p_settings_within_scope;
    loc_rate <= 4'h5 && !loc_sfes && width_code inside {3'b011, 3'b001};
  endproperty

  // Software may write Initialization control at any time, but once training
  // resumes the pause is not requested again until reset
  logic resume_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) resume_seen <= 1'b0;
    else if (pause_resume) resume_seen <= 1'b1;
  end
  property p_no_pause_after_resume;
    resume_seen |-> !pause_after_param;
  endproperty

  // PHY switches its receive clock only when requested, so once it has done
  // so the answer stays high until MBINIT enters or leaves REPAIRCLK. A stopped
  // run may lose the answer and then does not get it back, as that would raise
  // a reader request a second time for the same init req.
  logic start_q, clk_settled_q, in_repairclk_q, in_repairclk_unchanged,
      clock_lost;
  assign in_repairclk_unchanged = in_repairclk == in_repairclk_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      start_q <= 1'b0;
      clk_settled_q <= 1'b0;
      in_repairclk_q <= 1'b0;
      clock_lost <= 1'b0;
    end else begin
      start_q <= start;
      clk_settled_q <= clk_settled;
      in_repairclk_q <= in_repairclk;
      clock_lost <= clock_lost ||
                  start_seen && clk_settled_q && in_repairclk_unchanged &&
                      !clk_settled;
    end
  end
  property p_clock_settled_held;
    start && start_q && clk_settled_q && in_repairclk_unchanged |-> clk_settled;
  endproperty
  property p_lost_clock_not_regained;
    clock_lost |-> !clk_settled;
  endproperty

  if (LTSM_IS_DUT) begin : g_ltsm
    assert_ltsm_to_mbinit_runs_once_per_training: assert property (
        p_runs_once_per_training
    );

    assert_ltsm_to_mbinit_settings_stable_during_run: assert property (
        p_settings_stable_during_run
    );

    assert_ltsm_to_mbinit_no_pause_after_resume: assert property (
        p_no_pause_after_resume
    );

    assert_ltsm_to_mbinit_settings_within_scope: assert property (
        p_settings_within_scope
    );

    assert_ltsm_to_mbinit_settings_valid_at_start: assert property (
        p_settings_valid_at_start
    );

    assert_ltsm_to_mbinit_clock_settled_held: assert property (
        p_clock_settled_held
    );

    assert_ltsm_to_mbinit_lost_clock_not_regained: assert property (
        p_lost_clock_not_regained
    );
  end else begin : g_mbinit
    assume_ltsm_to_mbinit_runs_once_per_training: assume property (
        p_runs_once_per_training
    );

    assume_ltsm_to_mbinit_settings_stable_during_run: assume property (
        p_settings_stable_during_run
    );

    assume_ltsm_to_mbinit_no_pause_after_resume: assume property (
        p_no_pause_after_resume
    );

    assume_ltsm_to_mbinit_settings_within_scope: assume property (
        p_settings_within_scope
    );

    assume_ltsm_to_mbinit_settings_valid_at_start: assume property (
        p_settings_valid_at_start
    );

    assume_ltsm_to_mbinit_clock_settled_held: assume property (
        p_clock_settled_held
    );

    assume_ltsm_to_mbinit_lost_clock_not_regained: assume property (
        p_lost_clock_not_regained
    );
  end

endmodule
