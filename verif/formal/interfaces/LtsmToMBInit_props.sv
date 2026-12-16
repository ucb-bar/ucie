// What the LTSM promises MBInitSM. link_training_sm asserts it and mbinit
// assumes it. rst is the sub-state reset, held through RESET, so each training
// is one MBINIT run.

module LtsmToMBInit_props #(
  parameter bit LTSM_IS_DUT = 1'b1,
  parameter int SET_W = 16
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic loc_valid,
  input logic [SET_W-1:0] loc_bits,
  input logic [2:0] width_code,
  // The advertised rate and SFES, apart from the packed settings
  input logic [3:0] loc_rate,
  input logic loc_sfes,
  input logic pause_after_param,
  input logic pause_resume
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Set once a run has started, and once it has stopped
  logic ran, stopped;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      ran <= 1'b0;
      stopped <= 1'b0;
    end else begin
      if (start) ran <= 1'b1;
      if (ran && !start) stopped <= 1'b1;
    end

  // MBINIT runs once per training, and the LTSM may stop it at any time
  property p_once;
    stopped |-> !start;
  endproperty
  // The LTSM loads the settings it advertises as MBINIT starts, and they
  // and the width hold from then until reset
  property p_settings;
    ran |-> $stable({loc_valid, loc_bits, width_code});
  endproperty
  // Within scope the rate is at most 32 GT/s and Management Transport is
  // not advertised, and the Target Link Width is x16 or x8
  property p_scope;
    loc_rate <= 4'h5 && !loc_sfes && width_code inside {3'b011, 3'b001};
  endproperty
  // Software may write Initialization control at any time, but once
  // training resumes the pause is not asked for again until reset
  logic resumed;
  always_ff @(posedge clk or posedge rst)
    if (rst) resumed <= 1'b0;
    else if (pause_resume) resumed <= 1'b1;
  property p_pause_resume;
    resumed |-> !pause_after_param;
  endproperty

  if (LTSM_IS_DUT) begin : g_ltsm
    assert_lmi_once: assert property (p_once);
    assert_lmi_settings: assert property (p_settings);
    assert_lmi_pause_resume: assert property (p_pause_resume);
    assert_lmi_scope: assert property (p_scope);
  end else begin : g_mbinit
    assume_lmi_once: assume property (p_once);
    assume_lmi_settings: assume property (p_settings);
    assume_lmi_pause_resume: assume property (p_pause_resume);
    assume_lmi_scope: assume property (p_scope);
  end

endmodule
