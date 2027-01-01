// Adapter drives the gates, and the mainband takes any time to answer. The
// outputs of the mainband are free here, limited only by what adapter_mainband
// and adapter_mainband_sep prove about them.

module adapter_flit_gates_pins_props
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic tx_gate,
  input logic rx_wanted,
  input logic [6:2] format,
  input logic retry_on,
  input logic ready,
  input logic tx_shut,
  input logic tx_sink,
  input logic sink_shut,
  input logic sink_settled,
  input logic rx_shut,
  input logic lost_word,
  input logic may_cut,
  input logic [4:0] parity,
  input logic parity_follows,
  input logic link_gone,
  input logic link_over,
  input logic [3:0] rdi_status
);

  localparam logic [3:0] STS_ACTIVE = 4'b0001, STS_RETRAIN = 4'b1011;

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assume_adapter_mainband_tx_shut_held_until_gate_opens: assume property (
      tx_shut && !tx_gate |=> tx_shut || tx_gate
  );

  assume_adapter_mainband_sink_shut_held_until_sink: assume property (
      sink_shut && !tx_sink |=> sink_shut || tx_sink
  );
  if (!SEPARATE) begin : g_sink_at_once
    assume_adapter_mainband_sink_always_settled_with_one_clock: assume property (sink_settled);
  end

  assume_adapter_mainband_rx_shut_held_until_opened: assume property (
      rx_shut && !rx_wanted |=> rx_shut || rx_wanted
  );

  // Mainband applies a new Retry setting once all gates are shut. With one
  // clock only the timeout reports a lost word.
  logic retry_used;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) retry_used <= 1'b0;
    else if (tx_shut && rx_shut && sink_shut) retry_used <= retry_on;
  end

  // With a whole flit in each word no rest can be missing
  if (N_BYTES == 256) begin : g_whole_flits
    assume_adapter_mainband_no_lost_word_with_one_word_flits: assume property (!lost_word);
  end else begin : g_several_beats
    assume_adapter_mainband_retrain_only_for_open_flit: assume property (
        lost_word |-> retry_used && rdi_status == STS_ACTIVE &&
        !rx_wanted && !rx_shut && !may_cut
    );
  end

  assume_adapter_mainband_ready_held_while_open: assume property (
      ready ##1 $stable({format, retry_on}) |-> ready
  );

  assume_mainband_parity_setting_stays_applied: assume property (
      parity_follows ##1 $stable(parity) |-> parity_follows
  );

  assume_mainband_parity_applied_flag_falls_on_change: assume property (
      ##1 parity_follows && $past(parity_follows) |->
      $stable(parity)
  );

  assume_mainband_parity_applied_flag_rises_only_when_shut: assume property (
      ##1 $rose(parity_follows) |-> $past(tx_shut && rx_shut)
  );

  // Proven in parity_negotiation, where the remote waits for the local answer.
  // The Ack leaves one clock after it is given, so the setting is applied by
  // then. The undriven flop selects whether this holds, for the rules that need
  // it.
  logic remote_keeps;
  always_ff @(posedge clk) remote_keeps <= remote_keeps;

  assume_parity_negotiation_setting_applied_before_active: assume property (
      rdi_status == STS_ACTIVE && $past(rdi_status) == STS_RETRAIN &&
      !link_over && !$past(link_over) && !link_gone && remote_keeps |->
      parity_follows && $past(parity_follows) &&
      $past(parity_follows, 2)
  );

  assume_adapter_mainband_gates_shut_in_reset: assume property (@(posedge clk) disable iff (0)
    $past(rst) |-> tx_shut && rx_shut && sink_shut);

endmodule

bind D2DAdapterView adapter_flit_gates_pins_props u_pins (
  .clk, .rst(dom_rst), .tx_gate(u_fv.tx_gate), .rx_wanted(u_fv.rx_wanted),
  .format(u_fv.format), .retry_on(u_fv.retry_on), .ready(u_fv.ready),
  .tx_shut(u_fv.tx_shut), .tx_sink(u_fv.tx_sink),
  .sink_shut(dut.d2dMainband.io_state_txSinkSettled &&
             !dut.d2dMainband.io_state_txSinkCmd), .rx_shut(u_fv.rx_shut),
  .lost_word(u_fv.lost_word), .may_cut(u_fv.may_cut),
  .sink_settled(dut.d2dMainband.io_state_txSinkSettled),
  .parity(u_parity.setting), .parity_follows(u_parity.follows),
  .link_gone(dut.linkManager.responder.io_clearPending),
  .link_over(dut.linkManager.parity.io_linkOver), .rdi_status(rdi_plStateSts));
