// Checks that every RDI signal that the PHY drives is 0 after reset, data
// included. This needs only the first cycle after reset, so no block is black
// boxed.
module rdi_reset_values_fv (
  input logic clk,
  input logic rst,
  input logic plTrdy, plValid, plInbandPres, plError, plCError, plNfError,
  input logic plTrainError, plPhyInRecenter, plStallReq, plMaxSpeedmode,
  input logic plClkReq, plWakeAck, plCfgVld, plCfgCrd,
  input logic [511:0] plData,
  input logic [3:0] plStateSts,
  input logic [2:0] plSpeedmode, plLnkCfg,
  input logic [31:0] plCfg
);

  default clocking cb @(posedge clk); endclocking

  property p_zero_after_reset(value); $past(rst) |-> value == '0; endproperty

  assert_rdi_reset_values_pl_trdy: assert property (p_zero_after_reset(plTrdy));

  assert_rdi_reset_values_pl_valid: assert property (
      p_zero_after_reset(plValid)
  );

  assert_rdi_reset_values_pl_data: assert property (p_zero_after_reset(plData));

  assert_rdi_reset_values_pl_state_sts: assert property (
      p_zero_after_reset(plStateSts)
  );

  assert_rdi_reset_values_pl_inband_pres: assert property (
      p_zero_after_reset(plInbandPres)
  );

  assert_rdi_reset_values_pl_error: assert property (
      p_zero_after_reset(plError)
  );

  assert_rdi_reset_values_pl_correctable_error: assert property (
      p_zero_after_reset(plCError)
  );

  assert_rdi_reset_values_pl_nonfatal_error: assert property (
      p_zero_after_reset(plNfError)
  );

  assert_rdi_reset_values_pl_train_error: assert property (
      p_zero_after_reset(plTrainError)
  );

  assert_rdi_reset_values_pl_phy_in_recenter: assert property (
      p_zero_after_reset(plPhyInRecenter)
  );

  assert_rdi_reset_values_pl_stall_req: assert property (
      p_zero_after_reset(plStallReq)
  );

  assert_rdi_reset_values_pl_speedmode: assert property (
      p_zero_after_reset(plSpeedmode)
  );

  assert_rdi_reset_values_pl_max_speedmode: assert property (
      p_zero_after_reset(plMaxSpeedmode)
  );

  assert_rdi_reset_values_pl_lnk_cfg: assert property (
      p_zero_after_reset(plLnkCfg)
  );

  assert_rdi_reset_values_pl_clk_req: assert property (
      p_zero_after_reset(plClkReq)
  );

  assert_rdi_reset_values_pl_wake_ack: assert property (
      p_zero_after_reset(plWakeAck)
  );

  assert_rdi_reset_values_pl_cfg: assert property (p_zero_after_reset(plCfg));

  assert_rdi_reset_values_pl_cfg_valid: assert property (
      p_zero_after_reset(plCfgVld)
  );

  assert_rdi_reset_values_pl_cfg_credit: assert property (
      p_zero_after_reset(plCfgCrd)
  );

  cover_rdi_reset_values_out_of_reset: cover property ($past(rst) && !rst);

endmodule

bind LogicalPhyView rdi_reset_values_fv u_fv (.*);
