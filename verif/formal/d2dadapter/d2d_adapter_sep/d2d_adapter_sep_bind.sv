// Checker of d2d_adapter for the build with three clocks. The tag and the
// cycle from which the Link has settled are undriven, so any value is covered.
bind D2DAdapterView d2d_adapter_fv u_fv (
  .tracked_tag(), .watched_enables(), .settled(), .regs_play_along(),
  .credits_anew(),
  .alike_inside(u_inv_way_layer.alike_here || u_inv_way_remote.alike_here),
  .alike_to_remote(u_inv_mine.alike_inside), .watch_begins(),
  .mailbox_timeouts(dut.d2dSideband.mailbox.timeoutStreak), .*);

// Clocks and the inputs that change with them
module d2d_adapter_clocks_props
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rx_clk,
  input logic rst,
  input logic chip_rst,
  input logic dom_rst,
  input logic tx_rst,
  input logic rx_rst,
  input logic fdi_plRxActiveReq,
  input logic [3:0] fdi_plStateSts,
  input logic rdi_lpStallAck,
  input logic fdi_lpIrdy,
  input logic fdi_lpValid,
  input logic [8*N_BYTES-1:0] fdi_lpData,
  input logic [7:0] fdi_lpStream,
  input logic [3:0] fdi_lpStateReq,
  input logic fdi_lpLinkError,
  input logic fdi_lpRxActiveSts,
  input logic fdi_lpStallAck,
  input logic fdi_lpClkAck,
  input logic fdi_lpWakeReq,
  input logic [NC-1:0] fdi_lpCfg,
  input logic fdi_lpCfgVld,
  input logic fdi_lpCfgCrd,
  input logic rdi_plTrdy,
  input logic rdi_plValid,
  input logic [8*N_BYTES-1:0] rdi_plData,
  input logic [3:0] rdi_plStateSts,
  input logic rdi_plInbandPres,
  input logic rdi_plError,
  input logic rdi_plCError,
  input logic rdi_plNfError,
  input logic rdi_plTrainError,
  input logic rdi_plPhyInRecenter,
  input logic rdi_plStallReq,
  input logic [2:0] rdi_plSpeedmode,
  input logic rdi_plMaxSpeedmode,
  input logic [2:0] rdi_plLnkCfg,
  input logic rdi_plClkReq,
  input logic rdi_lpWakeReq,
  input logic rdi_plWakeAck,
  input logic [NC-1:0] rdi_plCfg,
  input logic rdi_plCfgVld,
  input logic rdi_plCfgCrd,
  input logic regs_mailboxSideband_req_valid,
  input logic [4:0] regs_mailboxSideband_req_bits_opcode,
  input logic [7:0] regs_mailboxSideband_req_bits_be,
  input logic [23:0] regs_mailboxSideband_req_bits_addr,
  input logic [63:0] regs_mailboxSideband_req_bits_wdata,
  input logic regs_mailboxSideband_resp_ready,
  input logic regs_sidebandRegTarget_req_ready,
  input logic regs_sidebandRegTarget_resp_valid,
  input logic [63:0] regs_sidebandRegTarget_resp_bits_rdata,
  input logic regs_sidebandRegTarget_resp_bits_unsupported,
  input logic regs_sidebandRegTarget_resp_bits_internalError,
  input logic [3:0] regs_remoteRegAccessThreshold,
  input logic regs_linkReset,
  input logic regs_swRetrain,
  input logic regs_rawFormatEnable,
  input logic regs_internalCorrError,
  input logic regs_internalNonFatalError,
  input logic regs_internalFatalError,
  input logic regs_linkDownError
);

  // Control clock runs during a reset, so it has at least one edge before
  // the reset ends. The start is a reset like any other. Without that edge a
  // flop on this clock keeps a free value, while the resets of the other two
  // clocks already fall.
  logic started, ticked;
  wire no_reset = rst || !chip_rst;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) started <= 1'b0;
    else started <= 1'b1;
  end
  always_ff @(posedge clk or posedge no_reset) begin
    if (no_reset) ticked <= 1'b0;
    else ticked <= 1'b1;
  end

  assume_adapter_clocks_start_in_reset: assume property (!started |-> chip_rst);

  assume_adapter_clocks_clk_in_reset: assume property (
      $past(chip_rst) && !chip_rst |-> $past(ticked)
  );

  // Clocks have no fixed ratio, and the two data clocks may be parked for
  // any time in every state. The Physical Layer receives nothing of FDI, so its
  // promises depend only on the wake handshake of RDI. "lclk must be available"
  // once `pl_wake_ack` is high, so the transmit clock returns for as long as
  // the Adapter keeps it awake. Nothing here waits for the receive clock.
  assume_adapter_clocks_clk_runs: assume property (s_eventually clk);

  assume_adapter_clocks_clk_runs_low: assume property (s_eventually !clk);
  wire tx_awake = rdi_lpWakeReq && rdi_plWakeAck;

  assume_adapter_clocks_tx_clk_runs: assume property (
      tx_awake |-> s_eventually (tx_clk || !tx_awake)
  );

  assume_adapter_clocks_tx_clk_runs_low: assume property (
      tx_awake |-> s_eventually (!tx_clk || !tx_awake)
  );

  // Counts the edges of the control clock without an edge of the transmit
  // clock. For any number of transmit edges in between, the flag differs until
  // clk has sampled it.
  localparam int PARKED = 32;
  logic flips, flips_q;
  logic [$clog2(PARKED + 1)-1:0] parked;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) flips <= 1'b0;
    else flips <= !flips_q;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {flips_q, parked} <= '0;
    end else begin
      flips_q <= flips;
      if (flips != flips_q) parked <= '0;
      else if (parked != $bits(parked)'(PARKED)) parked <= parked + 1'b1;
    end
  end

  cover_adapter_clocks_parked_linkerror: cover property (@(posedge clk)
    (rdi_plStateSts == STS_LINKERROR && tx_awake && !tx_rst) [*PARKED] ##0
      parked == $bits(parked)'(PARKED));

  cover_adapter_clocks_parked_linkreset: cover property (@(posedge clk)
    (rdi_plStateSts == STS_LINKRESET && tx_awake && !tx_rst) [*PARKED] ##0
      parked == $bits(parked)'(PARKED));

  // "Clock gating is not permitted in LinkError state", and RDI stays there for
  // 16 ms. The slowest transmit clock is 125 MHz, so it has about two million
  // edges in that time, and this requires only 16. Software may set the stay in
  // link_error_min_cycles, but not below 8 ms. The clock may still pause, for
  // example for a new rate, so its speed isn't restricted.
  //
  // Round is some edges of the transmit clock and then some of the control
  // clock. When RDI falls the gate for words may be about to open, with the
  // transmit side still in reset. The first round opens it and reports this to
  // the Adapter, and the second round shuts it. Only then does FDI follow. This
  // assumption holds RDI in the state and never moves it.
  localparam int ERROR_ROUNDS = 2;
  localparam int ERROR_EDGES = 8;
  wire in_error = rdi_plStateSts == STS_LINKERROR;
  logic in_error_q, tx_turn;
  logic [$clog2(ERROR_EDGES + 1)-1:0] tx_edges, clk_edges;
  logic [$clog2(ERROR_ROUNDS + 1)-1:0] error_rounds;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {in_error_q, tx_turn, clk_edges, error_rounds} <= '0;
    end else begin
      in_error_q <= in_error;
      if (!in_error || !in_error_q) begin
        tx_turn <= in_error;
        {clk_edges, error_rounds} <= '0;
      end else if (error_rounds != ERROR_ROUNDS) begin
        if (tx_turn) tx_turn <= tx_edges != ERROR_EDGES;
        else if (clk_edges != ERROR_EDGES - 1) begin
          clk_edges <= clk_edges + 1'b1;
        end else begin
          tx_turn <= 1'b1;
          clk_edges <= '0;
          error_rounds <= error_rounds + 1'b1;
        end
      end
    end
  end
  wire no_turn = dom_rst || !tx_turn;
  always_ff @(posedge tx_clk or posedge no_turn) begin
    if (no_turn) tx_edges <= '0;
    else if (tx_edges != ERROR_EDGES) tx_edges <= tx_edges + 1'b1;
  end

  assume_adapter_clocks_linkerror_lasts: assume property (
      @(posedge clk) disable iff (dom_rst)
      in_error_q && !in_error |-> error_rounds == ERROR_ROUNDS
  );

  // Remote may stop the receive clock permanently while the Rx handshake is
  // still open on a Link that is down. The handshake ends anyway.
  logic rx_flips, rx_flips_q;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) rx_flips <= 1'b0;
    else rx_flips <= !rx_flips_q;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rx_flips_q <= 1'b0;
    else rx_flips_q <= rx_flips;
  end
  wire rx_ran = rx_flips != rx_flips_q;
  wire rx_left_open = fdi_plRxActiveReq && fdi_lpRxActiveSts &&
    fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_ACTIVE &&
    rdi_plStateSts inside {STS_LINKRESET, STS_DISABLED};

  // Clock ran with the handshake open and has been stopped since, for much
  // longer than an answer of the gate takes to return over it
  logic rx_ran_open;
  logic [$bits(parked)-1:0] rx_still;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {rx_ran_open, rx_still} <= '0;
    end else begin
      rx_ran_open <= rx_left_open && (rx_ran || rx_ran_open);
      if (!rx_left_open || rx_ran) rx_still <= '0;
      else if (rx_still != $bits(rx_still)'(PARKED)) begin
        rx_still <= rx_still + 1'b1;
      end
    end
  end

  cover_adapter_clocks_rx_ends_parked: cover property (
      @(posedge clk) disable iff (rst || chip_rst || rx_rst)
      rx_ran_open && rx_still == $bits(rx_still)'(PARKED) && !rx_ran &&
        !fdi_plRxActiveReq
  );

  // Every input comes from a flop on the clock of its group, so it changes only
  // with a rising edge of that clock
  wire [$bits({
    fdi_lpStateReq, fdi_lpLinkError, fdi_lpRxActiveSts, fdi_lpStallAck,
    fdi_lpClkAck, fdi_lpWakeReq, fdi_lpCfg, fdi_lpCfgVld, fdi_lpCfgCrd,
    rdi_plStateSts, rdi_plInbandPres, rdi_plCError, rdi_plNfError,
    rdi_plTrainError, rdi_plPhyInRecenter, rdi_plSpeedmode, rdi_plMaxSpeedmode,
    rdi_plLnkCfg, rdi_plClkReq, rdi_plWakeAck, rdi_plCfg, rdi_plCfgVld,
    rdi_plCfgCrd, regs_mailboxSideband_req_valid,
    regs_mailboxSideband_req_bits_opcode, regs_mailboxSideband_req_bits_be,
    regs_mailboxSideband_req_bits_addr, regs_mailboxSideband_req_bits_wdata,
    regs_mailboxSideband_resp_ready, regs_sidebandRegTarget_req_ready,
    regs_sidebandRegTarget_resp_valid, regs_sidebandRegTarget_resp_bits_rdata,
    regs_sidebandRegTarget_resp_bits_unsupported,
    regs_sidebandRegTarget_resp_bits_internalError,
    regs_remoteRegAccessThreshold, regs_linkReset, regs_swRetrain,
    regs_rawFormatEnable, regs_internalCorrError, regs_internalNonFatalError,
    regs_internalFatalError, regs_linkDownError})-1:0]
    control_in = {
    fdi_lpStateReq, fdi_lpLinkError, fdi_lpRxActiveSts, fdi_lpStallAck,
    fdi_lpClkAck, fdi_lpWakeReq, fdi_lpCfg, fdi_lpCfgVld, fdi_lpCfgCrd,
    rdi_plStateSts, rdi_plInbandPres, rdi_plCError, rdi_plNfError,
    rdi_plTrainError, rdi_plPhyInRecenter, rdi_plSpeedmode, rdi_plMaxSpeedmode,
    rdi_plLnkCfg, rdi_plClkReq, rdi_plWakeAck, rdi_plCfg, rdi_plCfgVld,
    rdi_plCfgCrd, regs_mailboxSideband_req_valid,
    regs_mailboxSideband_req_bits_opcode, regs_mailboxSideband_req_bits_be,
    regs_mailboxSideband_req_bits_addr, regs_mailboxSideband_req_bits_wdata,
    regs_mailboxSideband_resp_ready, regs_sidebandRegTarget_req_ready,
    regs_sidebandRegTarget_resp_valid, regs_sidebandRegTarget_resp_bits_rdata,
    regs_sidebandRegTarget_resp_bits_unsupported,
    regs_sidebandRegTarget_resp_bits_internalError,
    regs_remoteRegAccessThreshold, regs_linkReset, regs_swRetrain,
    regs_rawFormatEnable, regs_internalCorrError, regs_internalNonFatalError,
    regs_internalFatalError, regs_linkDownError};

  assume_adapter_clocks_control_in: assume property (
      !$rose(clk) |-> $stable(control_in)
  );

  assume_adapter_clocks_transmit_in: assume property (
      !$rose(tx_clk) |-> $stable({
        fdi_lpIrdy, fdi_lpValid, fdi_lpData, fdi_lpStream, rdi_plTrdy,
        rdi_plStallReq})
  );

  assume_adapter_clocks_receive_in: assume property (
      !$rose(rx_clk) |->
        $stable({rdi_plValid, rdi_plData, rdi_plError})
  );

  // Stall request comes from the transmit clock and may not rise and fall
  // between two edges of the control clock
  assume_adapter_clocks_stall_req_held: assume property (@(posedge tx_clk)
    disable iff (tx_rst) $fell(rdi_plStallReq) |-> $past(rdi_lpStallAck));

endmodule

bind D2DAdapterView d2d_adapter_clocks_props u_clocks (.*);

bind D2DAdapterView promises_between_edges_props u_between (
  .clk, .tx_clk, .rx_clk, .rst(dom_rst), .rdi_sts(rdi_plStateSts),
  .inband_pres(rdi_plInbandPres), .phyinrecenter(rdi_plPhyInRecenter),
  .clk_req(rdi_plClkReq), .fdi_stallack(fdi_lpStallAck),
  .fdi_rx_active_sts(fdi_lpRxActiveSts), .rdi_stallreq(rdi_plStallReq),
  .rdi_stallack(rdi_lpStallAck), .lp_linkerror(rdi_lpLinkError),
  .fdi_stallreq(fdi_plStallReq), .fdi_rx_active_req(fdi_plRxActiveReq),
  .power_state_req_seen(u_fv.u_rdi_phy.power_state_req_seen),
  .asked(u_fv.u_rdi_phy.asked_q), .passing(u_fv.u_rdi_phy.passing),
  .down_wanted(u_fv.u_rdi_phy.down_wanted),
  .inband_pres_is_new(u_fv.u_rdi_phy.inband_pres_is_new),
  .was_low_long_enough(u_fv.u_rdi_phy.inband_pres_low_cycles ==
    u_fv.u_rdi_phy.MIN_INBAND_PRES_LOW_CYCLES),
  .was_linkerror_long_enough(u_fv.u_rdi_phy.linkerror_cycles ==
    u_fv.u_rdi_phy.LINK_ERROR_MIN),
  .was_in_linkerror(u_clocks.in_error_q),
  .clocks_saw_linkerror(u_clocks.error_rounds == u_clocks.ERROR_ROUNDS),
  .stall_acked_seen(u_fv.u_rdi_stall.stall_acked_seen),
  .carried_on(u_fv.u_rdi_stall.carried_on),
  .was_in_reset(u_fv.rdi_in_reset_q),
  .was_reset_long_enough(u_fv.reset_cycles == u_fv.RESET_MIN),
  .credits_are_back(u_fv.tx_credits_out == '0));
