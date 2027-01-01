// Checks parity between the flits in the whole Adapter. parity_negotiation
// proves the agreement. This module checks that RDI stays in Retrain for it,
// and the settings that the mainband receives.

module adapter_flit_gates_parity_props
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_status,
  input logic [3:0] rdi_request,
  input logic [3:0] fdi_status,
  input logic fdi_inband_pres,
  input logic tx_gate,
  input logic tx_sink,
  input logic tx_shut,
  input logic rx_wanted,

  // Receive side handshake with the Protocol Layer, and all gates shut
  input logic rx_request,
  input logic rx_user,
  input logic all_shut,
  input logic raw,
  input logic remote_keeps,
  input logic rsp_active_left,

  // Receive side shuts for a down state or for PM
  input logic closes,

  // Messages of the Adapter to the remote
  input logic sends,
  input logic [127:0] packet,

  // Setting for the mainband, and `follows` once it is applied
  input logic tx_on,
  input logic rx_on,
  input logic [2:0] inserts,
  input logic follows,

  // Parity negotiation
  input logic holds,
  input logic in_retrain,
  input logic retrain_starts,
  input logic has_flits,
  input logic link_gone,
  input logic link_over,
  input logic timed_out,
  input logic nak_received,

  // Register interface
  input logic error_valid,
  input logic [3:0] error_code,
  input logic status_tx,
  input logic status_rx,
  input logic status_nak
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Clocks for the flush of a Retrain, for the restart of the sequence numbers
  // and for the end of the handshake with the Protocol Layer
  localparam int OPEN_CLOCKS = 4;

  wire [4:0] setting = {tx_on, rx_on, inserts};

  // Active isn't requested from RDI while an answer is missing or the mainband
  // hasn't applied the setting
  assert_flit_gates_no_active_request_while_parity_waits: assert property (
      rdi_status == STS_RETRAIN && $past(rdi_status) == STS_RETRAIN && holds
      ##1 rdi_status == STS_RETRAIN && holds |-> rdi_request != REQ_ACTIVE
  );

  // Gate opens only with the agreed setting applied
  assert_mainband_parity_gates_open_only_with_setting_applied: assert property (
      ##1 $rose(tx_gate) || $rose(rx_wanted) |-> $past(follows)
  );

  // `pl_inband_pres` rises on FDI only once the mainband has applied the parity
  // setting. After that the Protocol Layer may request Active and send.
  assert_flit_gates_inband_pres_waits_for_parity_setting: assert property (
      ##1 $rose(fdi_inband_pres) |-> $past(follows)
  );

  // Parity can't change with a gate open, so all gates shut for a new setting,
  // even if FDI wasn't in Active yet
  assert_flit_gates_gates_shut_while_parity_negotiated: assert property (
      (!follows |-> !rx_wanted) and
      (##1 rdi_status == STS_RETRAIN && $past(rdi_status) == STS_RETRAIN |->
       !tx_gate)
  );

  // In Raw Format the sink serves the stall of FDI, and no parity setting waits
  // for it
  assert_flit_gates_sink_ends_before_parity_setting: assert property (
      (!raw && rdi_status == STS_RETRAIN && !is_active(fdi_status) && tx_shut)
      [*3] |-> !tx_sink
  );

  assert_flit_gates_tx_parity_setting_stable_while_open: assert property (
      tx_gate ##1 tx_gate |-> $stable({tx_on, inserts})
  );

  // End of a Link clears the setting, and RDI is down then
  assert_flit_gates_rx_parity_setting_stable_while_open: assert property (
      rx_wanted ##1 rx_wanted && !$past(link_over) |->
      $stable({rx_on, inserts})
  );

  assert_flit_gates_retrain_turns_parity_off: assert property (
      ##1 rdi_status == STS_RETRAIN && $past(rdi_status) == STS_ACTIVE
      |=> !tx_on && !rx_on
  );

  // Remote may send once it has the local Rsp.Active and RDI is in Active.
  // The answer can be from before a Retrain, so the gate is open by then. After
  // a down state of FDI the remote has to request Active again.
  wire fdi_down = fdi_status inside {STS_LINKRESET, STS_DISABLED,
                                     STS_LINKERROR};

  assert_flit_gates_active_response_only_with_gate_open: assert property (
      sends && is_msg(packet_t'(packet), CODE_ADAPTER0_RSP, SUB_ACTIVE) |->
      rx_wanted
  );

  assert_flit_gates_rx_gate_open_before_rdi_active: assert property (
      ##1 rdi_status == STS_ACTIVE && $past(rdi_status) == STS_RETRAIN &&
      rsp_active_left && !link_gone && !closes && !fdi_down && remote_keeps |->
      rx_wanted
  );

  // Gate that never opens would satisfy both rules, as no Rsp.Active is sent
  // and no Link comes up. The gate therefore has to open once the Protocol
  // Layer allows it and all gates have shut.
  wire may_open = (is_active(rdi_status) || rdi_status == STS_RETRAIN) &&
    rx_request && rx_user && follows && all_shut;
  logic [2:0] held_shut_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) held_shut_for <= '0;
    else if (rx_wanted || !may_open) held_shut_for <= '0;
    else held_shut_for <= held_shut_for + 3'd1;
  end

  assert_flit_gates_rx_gate_opens_in_time: assert property (held_shut_for < 3'(OPEN_CLOCKS));

  cover_flit_gates_rx_gate_open_before_rdi_active: cover property (
      ##1 rdi_status == STS_ACTIVE && $past(rdi_status) == STS_RETRAIN &&
      fdi_status == STS_RESET && rsp_active_left && rx_on
  );

  // parity_negotiation assumes these rules
  assert_flit_gates_parity_agreement_starts_with_retrain: assert property (
      ##1 retrain_starts == (in_retrain && !$past(in_retrain))
  );
  logic was_over;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_over <= 1'b0;
    else was_over <= link_gone && (was_over || link_over);
  end

  assert_flit_gates_parity_agreement_cleared_with_link: assert property (
      ##1 $fell(link_gone) |-> link_over || was_over || $past(link_over)
  );

  assert_flit_gates_parity_format_matches_link: assert property (
      ##1 !$stable(has_flits) |-> has_flits ? $past(!in_retrain) :
      link_over || $past(link_over)
  );

  // Raw Format has no parity
  assert_flit_gates_no_parity_in_raw: assert property (
      raw && fdi_status == STS_ACTIVE |-> !tx_on && !rx_on
  );

  // Remote that never answers is reported as an error of the parameter
  // exchange, with its code
  assert_flit_gates_parity_timeout_reported: assert property (
      timed_out |-> error_valid && error_code == 4'b0001
  );

  assert_flit_gates_parity_status_reported: assert property (
      status_tx == tx_on && status_rx == rx_on && status_nak == nak_received
  );

  cover_flit_gates_parity_both_ways_in_active: cover property (
      tx_on && rx_on && rdi_status == STS_ACTIVE && tx_gate
  );

  cover_flit_gates_parity_timeout_reported: cover property (timed_out);

endmodule

bind D2DAdapterView adapter_flit_gates_parity_props u_parity (
  .clk, .rst(dom_rst), .rdi_status(rdi_plStateSts),
  .rdi_request(rdi_lpStateReq), .fdi_status(fdi_plStateSts),
  .fdi_inband_pres(fdi_plInbandPres),
  .tx_gate(u_fv.tx_gate), .tx_sink(u_fv.tx_sink), .tx_shut(u_fv.tx_shut),
  .rx_wanted(u_fv.rx_wanted), .rx_request(fdi_plRxActiveReq),
  .rx_user(fdi_lpRxActiveSts),
  .all_shut(u_fv.tx_shut && !u_fv.tx_sink && u_pins.sink_shut &&
            u_fv.rx_shut), .raw(u_fv.raw),
  .remote_keeps(u_pins.remote_keeps),
  .rsp_active_left(dut.linkManager.responder.rspActiveLeft),
  .closes(dut.linkManager.rxQuiesce),
  .sends(dut.linkManager.io_sb_snd_valid),
  .packet(dut.linkManager.io_sb_snd_bits),
  .tx_on(dut.d2dMainband.io_state_flit_parity_control_tx),
  .rx_on(dut.d2dMainband.io_state_flit_parity_control_rx),
  .inserts(dut.d2dMainband.io_state_flit_parity_control_inserts),
  .follows(dut.d2dMainband.io_state_flit_parity_control_follows),
  .holds(dut.linkManager.parity.io_holdsRetrain),
  .in_retrain(dut.linkManager.parity.io_inRetrain),
  .retrain_starts(dut.linkManager.parity.io_retrainStarts),
  .has_flits(dut.linkManager.parity.io_hasFlits),
  .link_gone(dut.linkManager.responder.io_clearPending),
  .link_over(dut.linkManager.parity.io_linkOver),
  .timed_out(dut.linkManager.parity.io_timeout),
  .nak_received(dut.linkManager.parity.io_nakReceived),
  .error_valid(regs_adapterTimeout_valid),
  .error_code(regs_adapterTimeout_bits_enc),
  .status_tx(regs_flit_parityStatus_txRuns),
  .status_rx(regs_flit_parityStatus_rxRuns),
  .status_nak(regs_flit_parityStatus_nak));
