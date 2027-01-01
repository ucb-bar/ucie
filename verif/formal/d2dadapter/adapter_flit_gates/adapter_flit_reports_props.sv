// Checks the reports of the flit paths to the registers, and the settings from
// the registers
module adapter_flit_reports_props
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_status,
  input logic [2:0] lnk_cfg,

  // Events from the mainband
  input logic crc_error,
  input logic timed_out,
  input logic lost_place,
  input logic lost_word,
  input logic bad_ack,
  input logic bad_number,
  input logic buffer_error,
  input logic [63:0] parity_errors,

  // Reports to the registers
  input logic told_crc,
  input logic told_corrected,
  input logic told_broken,
  input logic [63:0] told_lanes,

  // Settings of the registers, and the values that arrive at their users
  input logic [3:0] injection_reg,
  input logic [3:0] injection,
  input logic injects,
  input logic told_injects,
  input logic [4:0] parity_reg,
  input logic [4:0] parity,
  input logic [39:0] retry_reg,
  input logic [39:0] retry_set,
  input logic [11:0] ignore_time,
  input logic [11:0] mainband_ignore_time,

  // Words with their handshakes and verdicts, at the Adapter's ports and at the
  // mainband
  input logic [4*8*N_BYTES+10:0] words,
  input logic [4*8*N_BYTES+10:0] mainband_words
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Errors that Retry corrects, alone or with a Retrain
  assert_flit_gates_corrected_error_reported: assert property (
      told_corrected == (timed_out || lost_place || lost_word)
  );

  // Errors that Retry can't correct
  assert_flit_gates_uncorrected_error_reported: assert property (
      told_broken == (bad_ack || bad_number || buffer_error)
  );

  assert_flit_gates_crc_error_reported: assert property (told_crc == crc_error);

  // Log has one bit for each Lane. It uses the width at which the bytes
  // arrived, which is that of the last Active of RDI.
  logic [2:0] cfg_q, cfg;
  logic [63:0] lanes;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cfg_q <= '0;
    else cfg_q <= cfg;
  end
  assign cfg = rdi_status == STS_ACTIVE ? lnk_cfg : cfg_q;
  always_comb begin
    lanes = '0;
    for (int b = 0; b < 64; b++) begin
      lanes[cfg < 3'd4 ? b & ((4 << cfg) - 1) : b] |= parity_errors[b];
    end
  end

  assert_flit_gates_parity_errors_logged_by_lane: assert property (told_lanes == lanes);

  assert_flit_gates_injection_settings_reach_mainband: assert property (injection == injection_reg);

  assert_flit_gates_injection_busy_reported: assert property (told_injects == injects);

  assert_flit_gates_parity_settings_reach_negotiation: assert property (parity == parity_reg);

  // Times of Retry depend on the rate and the width of the Link
  assert_flit_gates_retry_settings_and_link_config_used: assert property (
      retry_set == retry_reg && mainband_ignore_time == ignore_time
  );
  if (FORMATS[2]) begin : g_68b
    assert_flit_gates_fill_nop_count_reaches_mainband: assert property (
        D2DAdapterView.dut.retry.io_regs_fillNops ==
          D2DAdapterView.dut.io_regs_flit_retry_fillNops &&
        D2DAdapterView.dut.d2dMainband.io_state_flit_retry_settings_fillNops ==
          D2DAdapterView.dut.retry.io_mainband_settings_fillNops
    );
  end

  // Data interfaces connect to the mainband without logic in between
  assert_flit_gates_words_wired_to_mainband: assert property (words == mainband_words);

  cover_flit_gates_corrected_error_reported: cover property (told_corrected);

  cover_flit_gates_uncorrected_error_reported: cover property (told_broken);

  cover_flit_gates_parity_errors_logged_by_lane: cover property (
      $onehot(told_lanes) && !$onehot(parity_errors) &&
      rdi_status != STS_ACTIVE
  );

endmodule

bind D2DAdapterView adapter_flit_reports_props u_reports (
  .clk, .rst(dom_rst), .rdi_status(rdi_plStateSts), .lnk_cfg(rdi_plLnkCfg),
  .crc_error(dut.d2dMainband.io_state_flit_retry_crcError),
  .timed_out(dut.d2dMainband.io_state_flit_retry_events_timedOut),
  .lost_place(dut.d2dMainband.io_state_flit_retry_lostPlace),
  .lost_word(dut.d2dMainband.io_state_flit_retry_lostWord),
  .bad_ack(dut.d2dMainband.io_state_flit_retry_events_badAck),
  .bad_number(dut.d2dMainband.io_state_flit_retry_badNumber),
  .buffer_error(dut.d2dMainband.io_state_flit_retry_events_bufferError),
  .parity_errors(dut.d2dMainband.io_state_flit_parity_errors),
  .told_crc(dut.io_regs_flit_crcError),
  .told_corrected(dut.io_regs_flit_retryCorrected),
  .told_broken(dut.io_regs_flit_retryBroken),
  .told_lanes(dut.io_regs_flit_parityStatus_laneErrors),
  .injection_reg({dut.io_regs_flit_injection_regs_enable,
                  dut.io_regs_flit_injection_regs_count}),
  .injection({dut.d2dMainband.io_state_flit_injection_regs_enable,
              dut.d2dMainband.io_state_flit_injection_regs_count}),
  .injects(dut.d2dMainband.io_state_flit_injection_busy),
  .told_injects(dut.io_regs_flit_injection_busy),
  .parity_reg({dut.io_regs_flit_parity_txEnable,
               dut.io_regs_flit_parity_rxEnable,
               dut.io_regs_flit_parity_inserts}),
  .retry_reg({dut.io_regs_flit_retry_drainCycles,
              dut.io_regs_flit_retry_ignoreNs, rdi_plSpeedmode, rdi_plLnkCfg}),
  .retry_set({dut.retry.io_regs_drainCycles, dut.retry.io_regs_ignoreNs,
              dut.retry.io_speed, dut.retry.io_laneCount}),
  .ignore_time(dut.retry.io_mainband_settings_ignoreTime),
  .mainband_ignore_time(
    dut.d2dMainband.io_state_flit_retry_settings_ignoreTime),
  .words({dut.io_fdi_lpIrdy, dut.io_fdi_lpValid, dut.io_fdi_lpData,
          dut.io_fdi_plTrdy, dut.io_fdi_plValid, dut.io_fdi_plData,
          dut.io_fdi_plFlit_end, dut.io_fdi_plFlit_drop,
          dut.io_fdi_plFlit_cancel, dut.io_rdi_lpIrdy, dut.io_rdi_lpValid,
          dut.io_rdi_lpData, dut.io_rdi_plTrdy, dut.io_rdi_plValid,
          dut.io_rdi_plData}),
  .mainband_words({
    dut.d2dMainband.io_fdi_lpIrdy, dut.d2dMainband.io_fdi_lpValid,
    dut.d2dMainband.io_fdi_lpData, dut.d2dMainband.io_fdi_plTrdy,
    dut.d2dMainband.io_fdi_plValid, dut.d2dMainband.io_fdi_plData,
    dut.d2dMainband.io_fdi_flit_end, dut.d2dMainband.io_fdi_flit_drop,
    dut.d2dMainband.io_fdi_flit_cancel, dut.d2dMainband.io_rdi_lpIrdy,
    dut.d2dMainband.io_rdi_lpValid, dut.d2dMainband.io_rdi_lpData,
    dut.d2dMainband.io_rdi_plTrdy, dut.d2dMainband.io_rdi_plValid,
    dut.d2dMainband.io_rdi_plData}),
  .parity({dut.linkManager.parity.io_regs_txEnable,
           dut.linkManager.parity.io_regs_rxEnable,
           dut.linkManager.parity.io_regs_inserts}));
