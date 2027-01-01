// Software may reset a controller that hangs in training, and the error log in
// the registers must still report how far training progressed. The registers
// must therefore capture nothing from the layers during that reset. All layers
// must reset together, and the pins to the registers must be idle from the
// first cycle of the reset. The check runs on the chip's controller, as the
// chip selects the reset of the registers.

module controller_reset_fv (
  input logic clk,
  input logic rst,

  // Reset of the layers
  input logic controller_rst,

  // Inputs that the registers would capture, which are State N of the error log
  // and whether width and reversal are valid
  input logic [7:0] state_now,
  input logic link_valid,

  // Error Log 1, from state timeout up to internal error
  input logic [3:0] error_set,

  // Bits that the Adapter sets in its error status, the chip's own overflow
  // among them, and the Protocol Layer's pl_error
  input logic [5:0] uncorr_set,
  input logic [4:0] corr_set,
  input logic chip_overflow,
  input logic pl_error,

  // Current Lane Map, and the bandwidth bits of Link Status
  input logic map_valid,
  input logic bw_changed,
  input logic bw_changing,

  // LTSM, RDI and FDI states of the Adapter and the Protocol Layer at the
  // bridge, 0 for RESET
  input logic [3:0] lt_state,
  input logic [3:0] rdi_state,
  input logic [3:0] adapter_state,
  input logic [3:0] fdi_state,

  // Width requested by software, and training paused for software
  input logic width_is_asked,
  input logic paused,

  // Sideband's link node resets with the clock, so its forwarded clock ends
  // on a whole UI. An already present error of the remote is genuine.
  input logic node_error,
  input logic node_packet
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Error Log 0 starts with RESET as State N
  assert_controller_reset_error_log_state_reset: assert property (
      controller_rst |-> state_now == '0
  );

  assert_controller_reset_during_bandwidth_change: assert property (
      controller_rst |-> !link_valid
  );

  assert_controller_reset_no_errors_logged: assert property (
      controller_rst |-> error_set[2:0] == '0
  );

  assert_controller_reset_internal_error_only_from_node: assert property (
      controller_rst && error_set[3] |-> node_error || node_packet
  );

  // State that falls one clock late would look like a new LinkError, and
  // software would see an error reappear after it had cleared it
  assert_controller_reset_no_adapter_errors_logged: assert property (
      controller_rst |-> uncorr_set == {3'b0, chip_overflow, 2'b0} &&
        corr_set == '0 && !pl_error
  );

  assert_controller_reset_lane_map_not_logged: assert property (
      controller_rst |-> !map_valid
  );

  assert_controller_reset_no_bandwidth_change_logged: assert property (
      controller_rst |-> !bw_changed && !bw_changing
  );

  // assume_adapter_regs_layers_in_reset of the register checker relies on these
  // three, in reset and in the first cycle after
  assert_controller_reset_ltsm_in_reset: assert property (
      controller_rst |-> lt_state == '0
  );

  assert_controller_reset_rdi_in_reset: assert property (
      controller_rst |-> rdi_state == '0
  );

  assert_controller_reset_fdi_in_reset: assert property (
      controller_rst |-> fdi_state == '0 && adapter_state == '0
  );

  assert_controller_reset_layers_in_reset_one_cycle_after: assert property (
      controller_rst ##1 !controller_rst |->
        {lt_state, rdi_state, adapter_state, fdi_state} == '0
  );

  // Register checker also relies on these
  // (assume_adapter_regs_width_request_rises_in_retrain,
  // assume_pause_register_no_pause_in_reset)
  assert_controller_reset_no_width_request_or_pause: assert property (
      controller_rst |-> !width_is_asked && !paused
  );

  // Reset during training
  cover_controller_reset_during_training: cover property (
      !controller_rst && state_now == 8'h11 && link_valid ##1 controller_rst
  );

  cover_controller_reset_during_bandwidth_change: cover property (
      !controller_rst && bw_changing ##1 controller_rst
  );

  cover_controller_reset_with_node_error: cover property (
      !controller_rst ##1 controller_rst && error_set[3]
  );

endmodule

bind ChipControllerView controller_reset_fv u_fv (
  .clk,
  .rst,
  .controller_rst(controller.ucieDigital_logicalPhy.reset),
  .state_now(
    controller.ucieDigital_regBridge.io_regs_phyToRegs_errorLog_0_state),
  .link_valid(
    controller.ucieDigital_regBridge.io_regs_phyToRegs_errorLog_0_linkValid),
  .error_set({
    controller.ucieDigital_regBridge.io_regs_phyToRegs_errLog1Set_0_3,
    controller.ucieDigital_regBridge.io_regs_phyToRegs_errLog1Set_0_2,
    controller.ucieDigital_regBridge.io_regs_phyToRegs_errLog1Set_0_1,
    controller.ucieDigital_regBridge.io_regs_phyToRegs_errLog1Set_0_0
  }),
  .uncorr_set({
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_uncorrErrSet_5,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_uncorrErrSet_4,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_uncorrErrSet_3,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_uncorrErrSet_2,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_uncorrErrSet_1,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_uncorrErrSet_0
  }),
  .corr_set({
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_corrErrSet_4,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_corrErrSet_3,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_corrErrSet_2,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_corrErrSet_1,
    controller.ucieDigital_regBridge.io_regs_adapterToRegs_corrErrSet_0
  }),
  .chip_overflow(controller.ucieDigital_regBridge.io_chip_rxOverflow),
  .pl_error(
    controller.ucieDigital_regBridge.io_regs_d2dToVendor_plErrorReceived),
  .map_valid(
    controller.ucieDigital_regBridge.io_regs_phyToRegs_currentLaneMap_0_valid),
  .bw_changed(controller.ucieDigital_regBridge.io_regs_linkToRegs_bwChanged),
  .bw_changing(controller.ucieDigital_regBridge.io_regs_linkToRegs_bwChanging),
  .lt_state(controller.ucieDigital_regBridge.io_phyStatus_ltState),
  .rdi_state(controller.ucieDigital_logicalPhy.io_rdi_plStateSts),
  .adapter_state(controller.ucieDigital_regBridge.io_adapter_linkState),
  .fdi_state(controller.ucieDigital_regBridge.io_protoStatus_linkState),
  .width_is_asked(
    controller.ucieDigital_regBridge.io_phyStatus_widthIsAsked),
  .paused(controller.ucieDigital_regBridge.io_phyCtrl_trainingPaused),
  .node_error(controller.ucieDigital_logicalPhy.logPhySidebandChannel.linkNode
              .io_err_sbParityErrEvent),
  .node_packet(controller.ucieDigital_logicalPhy.logPhySidebandChannel.linkNode
               .io_rxOut_valid)
);
