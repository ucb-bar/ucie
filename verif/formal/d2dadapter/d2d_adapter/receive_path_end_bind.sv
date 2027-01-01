bind D2DAdapterView receive_path_end_props u_receive_path_end (
  .clk, .rst(u_fv.rst_checks), .rx_clk(u_fv.rx_clk),
  .rx_rst(u_fv.rx_rst),
  .timeout_cycles(regs_timeoutCycles), .rdi_active(u_fv.rdi_active),
  .fdi_active(u_fv.fdi_active),
  .rdi_up(u_fv.rdi_up), .inband_pres(rdi_plInbandPres),
  .stall_req(rdi_plStallReq), .words_may_come(u_fv.remote_may_be_active),
  .error_cause(u_fv.u_errors.error_owed || u_fv.u_errors.fatal_now ||
    u_fv.u_errors.may_be_fatal),
  .they_agree(u_fv.u_handshake.answered &&
    u_fv.u_handshake.goes_down(u_fv.u_handshake.open_sub)),
  .we_agree(u_fv.u_handshake.our_answer_out),
  .path_wanted(dut.linkManager.io_rx_path_wanted),
  .holds(dut.linkManager.rspHold),
  .hold_expired(dut.linkManager.rspHoldExpired),
  .word_in(rdi_plValid), .word_out(fdi_plValid),
  .error_in(rdi_plError), .error_out(fdi_plError),
  .rx_req(fdi_plRxActiveReq), .rx_sts(fdi_lpRxActiveSts),
  .way_open(u_fv.u_mainband.way_open), .flits_in_use(u_fv.flits_in_use));
