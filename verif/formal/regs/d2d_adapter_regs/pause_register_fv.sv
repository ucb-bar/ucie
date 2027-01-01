// PHY Initialization and Debug register, with which software pauses and
// resumes training.

module pause_register_fv
  import spec_ltsm_pkg::*;
#(
  parameter logic [14:0] INIT_ADDRESS
) (
  input logic clk,
  input logic rst,

  // Software's reset of the registers
  input logic link_rst,

  // Register bus
  input logic a_valid,
  input logic a_ready,
  input logic [2:0] a_opcode,
  input logic [14:0] a_address,
  input logic [3:0] a_mask,
  input logic [31:0] a_data,
  input logic d_valid,
  input logic [31:0] d_data,

  // Accesses over the sideband, of the remote or of the Protocol Layer
  input logic sb_valid,
  input logic sb_ready,
  input logic sb_write,
  input logic sb_is_64,
  input logic [23:0] sb_address,
  input logic [7:0] sb_be,
  input logic [63:0] sb_data,

  input logic [2:0] init_control,
  input logic resume,
  input logic resume_done,
  input logic paused,
  input logic [3:0] lt_state
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;
  localparam int RESUME_BIT = 5;

  wire bus_accessed = a_valid && a_ready &&
      a_address[14:2] == INIT_ADDRESS[14:2];
  wire bus_reads = bus_accessed && a_opcode == GET;
  wire bus_writes = bus_accessed && a_opcode != GET && a_mask[0];

  // It may also be the upper half of 64 bits
  wire sideband_low = sb_address == 24'(INIT_ADDRESS) && !sb_is_64 && sb_be[0];
  wire sideband_high = sb_address == 24'(INIT_ADDRESS - 15'h4) && sb_is_64 &&
      sb_be[4];
  wire sideband_writes = sb_valid && sb_ready && sb_write && (sideband_low ||
      sideband_high);
  wire [7:0] sideband_byte = sideband_high ? sb_data[39:32] : sb_data[7:0];
  wire any_write = bus_writes || sideband_writes;
  wire writes_resume = bus_writes && a_data[RESUME_BIT] ||
                       sideband_writes && sideband_byte[RESUME_BIT];

  // link_training_sm proves both of the PHY
  // (assert_link_training_training_pause_reported,
  // assert_link_training_no_pause_in_reset)
  assume_pause_register_resume_done_when_paused: assume property (
      resume_done == (resume && paused)
  );

  assume_pause_register_no_pause_in_reset: assume property (
      lt_state == LT_RESET |-> !paused
  );

  ////////////////
  // Assertions //
  ////////////////
  // "Initialization control" is RW, "Default is 000b"
  logic [2:0] expected_init_control;
  always_ff @(posedge clk) begin
    if (rst || link_rst) expected_init_control <= '0;
    else if (sideband_writes) expected_init_control <= sideband_byte[2:0];
    else if (bus_writes) expected_init_control <= a_data[2:0];
  end

  assert_pause_register_init_control_holds_last_write: assert property (
      init_control == expected_init_control
  );

  assert_pause_register_reads_control_and_resume: assert property (
      bus_reads |-> d_valid && d_data[2:0] == init_control &&
                d_data[RESUME_BIT] == resume
  );

  // "When training has paused, ... hardware resumes training on any of the
  // following triggers: A 0b-to-1b transition on 'Resume Training' bit". A
  // transition before the pause therefore has no effect. A second write while
  // the PHY accepts the first one has no additional effect.
  assert_pause_register_write_during_pause_resumes: assert property (
      paused && writes_resume && !resume && !link_rst ##1 paused && !link_rst |->
        resume
  );

  assert_pause_register_resume_only_by_write: assert property (
      $rose(resume) |-> $past(paused && writes_resume)
  );

  assert_pause_register_no_resume_at_pause_start: assert property (
      $rose(paused) |-> !resume
  );

  // Resume is also cleared if the pause ends by itself
  assert_pause_register_resume_low_after_pause: assert property (
      !paused |=> !resume
  );

  ////////////
  // Covers //
  ////////////
  cover_pause_register_resumed: cover property ($rose(resume) && paused);

  cover_pause_register_written_before_pause: cover property (
      !paused && writes_resume ##[1:4] $rose(paused)
  );

  // Remote ends the pause in the cycle of software's write
  cover_pause_register_written_as_pause_ends: cover property (
      paused && writes_resume ##1 !paused ##[1:4] $rose(paused)
  );

  cover_pause_register_resumed_over_sideband: cover property (
      paused && sideband_writes && writes_resume ##1 resume
  );

endmodule

bind D2DAdapterRegsView pause_register_fv #(
  .INIT_ADDRESS(15'(verif_cfg_pkg::LINK_TEST_BASE - 32'h1100 + 32'h100C))
) u_pause (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset),
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_address(bus_a_bits_address), .a_mask(bus_a_bits_mask),
  .a_data(bus_a_bits_data), .d_valid(bus_d_valid), .d_data(bus_d_bits_data),
  .sb_valid(dut.io_regs_sidebandRegTarget_req_valid),
  .sb_ready(dut.io_regs_sidebandRegTarget_req_ready),
  .sb_write(dut.io_regs_sidebandRegTarget_req_bits_write),
  .sb_is_64(dut.io_regs_sidebandRegTarget_req_bits_is64),
  .sb_address(dut.io_regs_sidebandRegTarget_req_bits_logicalOffset),
  .sb_be(dut.io_regs_sidebandRegTarget_req_bits_be),
  .sb_data(dut.io_regs_sidebandRegTarget_req_bits_wdata),
  .init_control(phy_ctrl_phyInitControl),
  .resume(phy_ctrl_resumeTrainingPending),
  .resume_done(phy_ctrl_resumeTrainingDone),
  .paused(phy_ctrl_trainingPaused), .lt_state(phy_status_ltState));
