// Design with an Adapter model below and a user model above it. A design
// with separate data clocks has two additional pins. A testbench may replace
// the design by a module with the same pins.
`ifndef PROTOCOL_DESIGN
`define PROTOCOL_DESIGN ProtocolLayerView
`endif
module protocol_harness;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import layer_types_pkg::*;
  import protocol_test_pkg::*;
  import protocol_user_types_pkg::*;

  // Two resets that may occur at any time. The design extends them, and the
  // testbench follows the resulting reset.
  wire reset;
  logic power_on_reset = 1;
  user_status_s status;

  clock_reset_if clock_reset ();

  // Adapter model keeps the original receive clock. Only the design's clock
  // stops between words, so a word may arrive with the first edge after a stop.
  fdi_if fdi (
    .clock (clock_reset.clock),
    .reset (reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock_source)
  );
  clock_start_if receive_start (
    .clock (clock_reset.receive_clock),
    .reset (reset),
    .needs_training (1'b0),
    .is_over (1'b1),
    .gate_is_open (1'b1)
  );

  // Transmit clock runs in each training from Reset. In Retrain it may
  // pause, and runs again before the link continues.
  clock_start_if transmit_start (
    .clock (clock_reset.transmit_clock),
    .reset (reset || fdi.pl_state_sts != StatusReset),
    .needs_training (1'b1),
    .is_over (fdi.pl_inband_pres),
    .gate_is_open (clock_reset.transmit_gate_is_open)
  );
  stall_again_if stall_again (
    .reset (reset),
    .lp_stallack (fdi.lp_stallack),
    .pl_stallreq (fdi.pl_stallreq)
  );
  assign clock_reset.word_waits = fdi.pl_valid || fdi.pl_error ||
                                  receive_start.is_requested;

  // "Clock gating is not permitted in LinkError state", nor in Active or during
  // a stall
  assign clock_reset.transmit_is_needed =
      is_active(fdi.pl_state_sts) || fdi.pl_stallreq || fdi.lp_stallack ||
      fdi.pl_state_sts === StatusLinkError &&
          !transmit_start.rests_anywhere ||
      transmit_start.is_requested || transmit_start.is_called_back;

  protocol_user_if user (
    .clock (clock_reset.clock),
    .reset (reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock),
    .fdi_state (fdi.pl_state_sts)
  );
  assign user.status = status;

  initial begin
    @(negedge clock_reset.reset);
    power_on_reset = 0;
  end

  // In the chip, software's reset of the controller comes from a flop that the
  // chip reset sets. In the testbench the chip reset doesn't set this flop, so
  // it has to reset the design alone.
  always @(posedge clock_reset.clock)
    clock_reset.controller_reset <= clock_reset.controller_reset_next;

  // Unused in Raw Format on a die without Retimer and Retry
  assign fdi.lp_corrupt_crc = 0;
  assign fdi.lp_dllp_valid = 0;
  assign fdi.lp_retimer_crd = 0;
  assign fdi.pl_retimer_crd = 0;

  `PROTOCOL_DESIGN dut (
    .clk (clock_reset.clock),
    .rst (power_on_reset || clock_reset.controller_reset),
    .chip_rst (clock_reset.reset),
`ifdef PROTOCOL_HAS_DATA_CLOCKS
    .tx_clk (clock_reset.transmit_clock),
    .rx_clk (clock_reset.receive_clock),
`endif
    .dom_rst (reset),
    .tx_rst (),
    .rx_rst (),
    .fdi_txLclk (clock_reset.transmit_clock),
    .fdi_rxLclk (clock_reset.receive_clock),
    .fdi_lpIrdy (fdi.lp_irdy),
    .fdi_lpValid (fdi.lp_valid),
    .fdi_lpData (fdi.lp_data[WORD_BITS-1:0]),
    .fdi_lpStream (fdi.lp_stream),
    .fdi_plTrdy (fdi.pl_trdy),
    .fdi_plValid (fdi.pl_valid),
    .fdi_plData (fdi.pl_data[WORD_BITS-1:0]),
    .fdi_plStream (fdi.pl_stream),
    .fdi_lpStateReq (fdi.lp_state_req),
    .fdi_lpLinkError (fdi.lp_linkerror),
    .fdi_plStateSts (fdi.pl_state_sts),
    .fdi_plInbandPres (fdi.pl_inband_pres),
    .fdi_plRxActiveReq (fdi.pl_rx_active_req),
    .fdi_lpRxActiveSts (fdi.lp_rx_active_sts),
    .fdi_plError (fdi.pl_error),
    .fdi_plCError (fdi.pl_cerror),
    .fdi_plNfError (fdi.pl_nferror),
    .fdi_plTrainError (fdi.pl_trainerror),
    .fdi_plPhyInRecenter (fdi.pl_phyinrecenter),
    .fdi_plPhyInL1 (fdi.pl_phyinl1),
    .fdi_plPhyInL2 (fdi.pl_phyinl2),
    .fdi_plProtocol (fdi.pl_protocol),
    .fdi_plProtocolFlitFmt (fdi.pl_protocol_flitfmt),
    .fdi_plProtocolVld (fdi.pl_protocol_vld),
    .fdi_plStallReq (fdi.pl_stallreq),
    .fdi_lpStallAck (fdi.lp_stallack),
    .fdi_plSpeedmode (fdi.pl_speedmode),
    .fdi_plMaxSpeedmode (fdi.pl_max_speedmode),
    .fdi_plLnkCfg (fdi.pl_lnk_cfg),
    .fdi_plClkReq (fdi.pl_clk_req),
    .fdi_lpClkAck (fdi.lp_clk_ack),
    .fdi_lpWakeReq (fdi.lp_wake_req),
    .fdi_plWakeAck (fdi.pl_wake_ack),
    .fdi_plCfg (fdi.pl_cfg[verif_cfg_pkg::NC-1:0]),
    .fdi_plCfgVld (fdi.pl_cfg_vld),
    .fdi_plCfgCrd (fdi.pl_cfg_crd),
    .fdi_lpCfg (fdi.lp_cfg[verif_cfg_pkg::NC-1:0]),
    .fdi_lpCfgVld (fdi.lp_cfg_vld),
    .fdi_lpCfgCrd (fdi.lp_cfg_crd),
    .ctrl_requestActive (user.requests[UserRequestActive]),
    .ctrl_requestRetrain (user.requests[UserRequestRetrain]),
    .ctrl_requestLinkReset (user.requests[UserRequestLinkReset]),
    .ctrl_requestDisable (user.requests[UserRequestDisabled]),
    .ctrl_requestLinkError (user.requests[UserRequestLinkError]),
    .ctrl_corrProtoReport (user.enables.correctable),
    .ctrl_nonFatalProtoReport (user.enables.nonfatal),
    .ctrl_fatalProtoReport (user.enables.fatal),
    .status_linkState (status.link_state),
    .status_negotiatedProtocolValid (status.protocol_valid),
    .status_negotiatedProtocol (status.protocol),
    .status_negotiatedFlitFormat (status.format),
    .status_stalled (status.stalled),
    .status_phyInRecenter (status.phyinrecenter),
    .status_phyInL1 (status.phyinl1),
    .status_phyInL2 (status.phyinl2),
    .status_speedmode (status.speedmode),
    .status_maxSpeedmode (status.max_speedmode),
    .status_lnkCfg (status.lnk_cfg),
    .status_errCorrectable (status.correctable_error),
    .status_errUncorrectable (status.uncorrectable_error),
    .status_fdiNonFatalError (status.nonfatal_error),
    .status_fdiFatalError (status.fatal_error),
    .mainbandTx_ready (user.word_ready),
    .mainbandTx_valid (user.word_valid),
    .mainbandTx_bits_data (user.word),
    .mainbandRx_valid (user.received_valid),
    .mainbandRx_bits_data (user.received_word)
  );

  // Agent's bus is as wide as the widest one of the spec
  if (verif_cfg_pkg::NC < CONFIG_WIDTH_MAX) begin : gen_unused_config_pins
    assign fdi.lp_cfg[CONFIG_WIDTH_MAX-1:verif_cfg_pkg::NC] = '0;
  end

  pin_trace trace (.fdi (fdi), .user (user));

  initial begin
    test_common_pkg::set_time_format();
    uvm_config_db #(virtual fdi_if)::set(null, "uvm_test_top.*", "vif", fdi);
    uvm_config_db #(virtual protocol_user_if)::set(
        null, "uvm_test_top.*", "vif", user);
    uvm_config_db #(virtual clock_reset_if)::set(
        null, "uvm_test_top*", "clock_reset_vif", clock_reset);
    uvm_config_db #(virtual clock_start_if)::set(
        null, "uvm_test_top*", "receive_start_vif", receive_start);
    uvm_config_db #(virtual clock_start_if)::set(
        null, "uvm_test_top*", "transmit_start_vif", transmit_start);
    uvm_config_db #(virtual stall_again_if)::set(
        null, "uvm_test_top.*", "stall_again_vif", stall_again);
    run_test();
  end
endmodule
