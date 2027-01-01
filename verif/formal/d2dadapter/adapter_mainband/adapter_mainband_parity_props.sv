// Checks the parity between the flits at the connection to the flit paths.
// link_parity proves its counts and sums. The flop that marks parity as due is
// free here, so all rules of the paths hold with parity at any time that
// link_parity allows.

module adapter_mainband_parity_props
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rx_clk,
  input logic rst,
  input logic dom_rst,
  input logic tx_rst,
  input logic rx_rst,
  input logic tx_gate,
  input logic rx_wanted,
  input logic tx_closed,
  input logic tx_shut,
  input logic tx_gate_in,
  input logic rx_wanted_in,
  input logic parity_tx,
  input logic parity_rx,
  input logic [2:0] parity_inserts,
  input logic parity_follows,
  input logic parity_tx_in,
  input logic parity_rx_in,
  input logic [2:0] parity_inserts_in,
  input logic tx_sink,
  input logic rx_shut,

  // Error of each Lane as a level of the receive clock, and its report to
  // the registers
  input logic [63:0] rx_errors,
  input logic [63:0] parity_errors,

  // Free inputs that select any Lane and set whether its error is high after
  // the next edge
  input logic [5:0] lane,
  input logic rx_error_in,
  input logic tx_on,
  input logic [2:0] tx_inserts,
  input logic rx_on,
  input logic [2:0] rx_inserts,
  input logic tx_parity,
  input logic rx_parity,
  input logic tx_acts,
  input logic rx_parity_rst,

  // Free inputs that set whether parity is due after the next edge
  input logic tx_due_in,
  input logic rx_due_in,
  input logic rdi_irdy,
  input logic rdi_valid,
  input logic [8*N_BYTES-1:0] rdi_data,
  input logic rdi_trdy,
  input logic rdi_rx_valid
);

  default disable iff (rst || dom_rst);

  function automatic bit fits(input logic [2:0] code);
    return code < 3 && (64 << code) >= N_BYTES;
  endfunction

  // Signals between the flit paths and the parity block
  wire path_irdy = AdapterMainbandView.dut.parityTx.io_irdy;
  wire path_valid = AdapterMainbandView.dut.parityTx.io_valid;
  wire [8*N_BYTES-1:0] path_data = AdapterMainbandView.dut.parityTx.io_data;
  wire path_trdy = AdapterMainbandView.dut.parityTx.io_trdy;
  wire path_rx_valid = AdapterMainbandView.dut.rx.io_rdi_valid;

  //////////////////////
  // Parity due flags //
  //////////////////////
  // Both flops take any value on the edge of their own clock
  logic tx_due, rx_due;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) tx_due <= 1'b0;
    else tx_due <= tx_due_in;
  end
  always_ff @(posedge rx_clk or posedge rx_parity_rst) begin
    if (rx_parity_rst) rx_due <= 1'b0;
    else rx_due <= rx_due_in;
  end

  assume_mainband_parity_tx_parity_matches_reference_flag: assume property (
    disable iff (0) tx_parity == tx_due);

  assume_mainband_parity_rx_parity_matches_reference_flag: assume property (
    disable iff (0) rx_parity == rx_due);

  // link_parity proves each of these. Parity starts only after a beat, ends
  // with a beat, and stops one clock after its direction is turned off.
  wire tx_beat = rdi_irdy && rdi_valid && rdi_trdy;

  assume_mainband_parity_parity_starts_only_after_rdi_beat: assume property (
    @(posedge tx_clk) disable iff (tx_rst)
    !tx_due && tx_due_in |-> tx_beat && tx_on && !tx_acts);

  assume_mainband_parity_no_parity_when_disabled: assume property (
    @(posedge tx_clk) disable iff (tx_rst)
    !tx_on || tx_acts |-> !tx_due_in);

  assume_mainband_parity_parity_beat_held_until_accepted: assume property (
    @(posedge tx_clk) disable iff (tx_rst)
    tx_due && !tx_due_in |-> tx_beat || !tx_on || tx_acts);

  assume_mainband_parity_parity_ends_eventually: assume property (
    @(posedge tx_clk) disable iff (tx_rst)
    s_eventually !tx_due);

  assume_mainband_parity_no_rx_parity_when_disabled: assume property (
    @(posedge rx_clk)
    disable iff (rx_rst) !rx_on |-> !rx_due_in);

  ///////////////////////////
  // Parity and flit paths //
  ///////////////////////////
  // Without parity RDI carries exactly the signals of the path, in the same
  // clock
  assert_mainband_parity_path_unchanged_without_parity: assert property (
    @(posedge tx_clk) disable iff (tx_rst)
    !tx_parity |-> rdi_irdy == path_irdy && rdi_valid == path_valid &&
    rdi_data == path_data && path_trdy == rdi_trdy);

  // link_parity assumes this
  assert_mainband_parity_parity_beat_only_when_enabled: assert property (
    @(posedge tx_clk) disable iff (tx_rst)
    tx_parity |-> tx_on);

  assert_mainband_parity_parity_beat_offered_without_gap: assert property (
    @(posedge tx_clk) disable iff (tx_rst)
    tx_parity |-> rdi_irdy && rdi_valid && !path_trdy);

  assert_mainband_parity_flit_path_gets_all_but_parity: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst) path_rx_valid == (rdi_rx_valid && !rx_parity));

  // New number of bytes arrives while parity is still on at the transmit
  // side. The number can be invalid, but no offer uses it before parity is off.
  logic was_on;
  logic [2:0] first_inserts;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) begin
      {was_on, first_inserts} <= '0;
    end else begin
      was_on <= tx_on;
      if (!was_on) first_inserts <= tx_inserts;
    end
  end

  assert_mainband_parity_tx_parity_held_until_accepted: assert property (
    @(posedge tx_clk) disable iff (tx_rst)
    tx_on && (was_on && tx_inserts != first_inserts || !fits(tx_inserts)) &&
    !tx_acts |-> !path_irdy && !tx_parity);

  assert_mainband_parity_rx_parity_only_with_built_count: assert property (
    @(posedge rx_clk) disable iff (rx_rst)
    rx_on |-> fits(rx_inserts));

  // Receive clock can be stopped while the setting changes, and the change
  // is complete by the first edge
  logic rx_first_edge;
  always_ff @(posedge rx_clk or posedge rx_parity_rst) begin
    if (rx_parity_rst) rx_first_edge <= 1'b1;
    else rx_first_edge <= 1'b0;
  end

  assert_mainband_parity_rx_parity_held_until_received: assert property (
    @(posedge rx_clk) disable iff (rx_rst)
    ##1 !$stable({rx_on, rx_inserts}) |-> rx_parity_rst || rx_first_edge);

  // `lp_stallack` rises after the gate has shut, so no parity may remain
  assert_mainband_parity_no_output_when_tx_closed: assert property (
    @(posedge tx_clk) disable iff (tx_rst)
    tx_closed |-> !rdi_irdy && !rdi_valid);

  ////////////////////
  // Agreed setting //
  ////////////////////
  // The link manager opens a gate only once `parity_follows` is high. Until
  // both gates are shut, both sides keep the setting of that time, whatever is
  // requested since. The sink accepts flits without RDI, so it doesn't count.
  wire gates_wanted = tx_gate || rx_wanted;
  logic [4:0] agreed;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) agreed <= '0;
    else if (!gates_wanted && parity_follows) begin
      agreed <= {parity_tx, parity_rx, parity_inserts};
    end
  end

  // Proven in parity_negotiation. The amount is never less than a word. Both
  // directions are off as it changes, and each turns on only once the mainband
  // has applied the off state.
  logic off_followed;
  wire inserts_rest = parity_inserts_in == parity_inserts;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      off_followed <= 1'b0;
    end else begin
      off_followed <= !parity_tx && inserts_rest &&
        (parity_follows || off_followed);
    end
  end

  assume_mainband_parity_insert_count_is_built: assume property (
    @(posedge clk) disable iff (0)
    parity_tx_in || parity_rx_in |-> fits(parity_inserts_in));

  assume_mainband_parity_insert_count_changes_only_when_off: assume property (
    @(posedge clk)
    !inserts_rest |-> !parity_tx_in && !parity_rx_in);

  assume_mainband_parity_tx_enable_rises_only_when_applied: assume property (
    @(posedge clk)
    !parity_tx && parity_tx_in |-> parity_follows || off_followed);

  assume_mainband_parity_rx_enable_rises_only_when_applied: assume property (
    @(posedge clk)
    !parity_rx && parity_rx_in |-> parity_follows);

  assume_mainband_parity_gates_open_only_with_setting_applied: assume property (
    @(posedge clk)
    !tx_gate && tx_gate_in || !rx_wanted && rx_wanted_in |->
    parity_follows);

  assert_mainband_parity_setting_stays_applied: assert property (@(posedge clk)
    parity_follows ##1 $stable({parity_tx, parity_rx, parity_inserts}) |->
    parity_follows);

  assert_mainband_parity_applied_flag_falls_on_change: assert property (
    @(posedge clk)
    ##1 parity_follows && $past(parity_follows) |->
    $stable({parity_tx, parity_rx, parity_inserts}));

  assert_mainband_parity_applied_flag_rises_only_when_shut: assert property (
    @(posedge clk)
    ##1 $rose(parity_follows) |-> $past(tx_shut && rx_shut));

  // Setting is applied in bounded time, so a side that only answers never
  // keeps the Link in Retrain. All gates have to be shut, and the change needs
  // only edges of the local clocks.
  wire [4:0] wanted = {parity_tx, parity_rx, parity_inserts};
  wire follow_due = !gates_wanted && !tx_sink && tx_shut && rx_shut &&
    !parity_follows;
  wire turn;
  logic [5:0] follow_wait;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      follow_wait <= '0;
    end else begin
      follow_wait <= !follow_due ||
        wanted != {parity_tx_in, parity_rx_in, parity_inserts_in} ? '0 :
        follow_wait + 6'(turn && follow_wait != '1);
    end
  end
  localparam int FOLLOW_MAX = SEPARATE ? 45 : 4;

  assert_mainband_parity_setting_applied_in_time: assert property (
    @(posedge clk)
    follow_wait <= 6'(FOLLOW_MAX));
  if (SEPARATE) begin : g_turns
    assign turn = AdapterMainbandView.u_fv.g_tx_turns.any_turn;
  end else begin : g_clocks
    assign turn = 1'b1;
  end

  // Off state has reached the transmit clock too by then, and it clears the
  // count there
  assert_mainband_parity_setting_applied_in_tx_clock: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) parity_follows |->
    tx_on == parity_tx && tx_inserts == parity_inserts);

  assert_mainband_parity_rx_uses_agreed_setting: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst) rx_wanted && gates_wanted |->
    {rx_on, rx_inserts} == {agreed[3], agreed[2:0]});

  assert_mainband_parity_tx_uses_agreed_setting: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) tx_gate && (path_irdy || tx_parity) |->
    {tx_on, tx_inserts} == {agreed[4], agreed[2:0]});

  // Without an Ack no parity is sent and none is accepted, separately for each
  // direction
  assert_mainband_parity_no_tx_parity_without_ack: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) tx_parity && tx_gate |-> agreed[4]);

  assert_mainband_parity_no_rx_parity_without_ack: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst) rx_parity && rx_wanted |-> agreed[3]);

  ////////////////////////////
  // Parity error reporting //
  ////////////////////////////
  // link_parity proves that a level lasts for many words, high or low. Far
  // fewer are enough here, even if several arrive in one control clock.
  localparam int LEVEL_EDGES = 64;
  logic [5:0] same_lane;
  always_ff @(posedge clk) same_lane <= same_lane;

  assume_mainband_parity_checked_lane_is_stable: assume property (
    disable iff (0) lane == same_lane);
  logic rx_error;
  logic [6:0] level_edges;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) begin
      {rx_error, level_edges} <= '0;
    end else begin
      rx_error <= rx_error_in;
      level_edges <= rx_error_in != rx_error ? 7'd1 :
        level_edges + 7'(level_edges != 7'(LEVEL_EDGES));
    end
  end

  assume_mainband_parity_error_level_is_registered: assume property (
    disable iff (0)
    rx_errors[lane] == rx_error);

  assume_mainband_parity_error_level_lasts_64_edges: assume property (
    disable iff (rx_rst)
    rx_error_in != rx_error |-> level_edges == 7'(LEVEL_EDGES));

  // Each rise becomes one pulse for the registers, on the same Lane
  logic [1:0] errors, told;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) errors <= '0;
    else errors <= errors + 2'(rx_error_in && !rx_error);
  end
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) told <= '0;
    else told <= told + 2'(parity_errors[lane]);
  end

  assert_mainband_parity_error_reported_only_once: assert property (
    @(posedge clk)
    parity_errors[lane] |-> errors != told);
  localparam int TOLD_CLOCKS = 5;
  logic [2:0] untold;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      untold <= '0;
    end else begin
      untold <= errors == told || parity_errors[lane] ? '0 :
        untold + 3'(untold != '1);
    end
  end

  assert_mainband_parity_error_reported_in_time: assert property (@(posedge clk)
    untold <= 3'(TOLD_CLOCKS));

  cover_mainband_parity_second_error: cover property (@(posedge clk)
    parity_errors[lane] && told == 2'd1);

  cover_mainband_parity_parity_beat_while_gate_closes: cover property (
    @(posedge tx_clk)
    tx_parity && $fell(tx_gate) ##[1:$] tx_shut);

  cover_mainband_parity_rx_parity_beat: cover property (@(posedge rx_clk)
    rx_parity && rdi_rx_valid && rx_wanted);

  cover_mainband_parity_second_setting_applied: cover property (@(posedge clk)
    parity_tx && parity_follows && tx_gate ##[1:$]
    !parity_tx && parity_follows && tx_gate);

endmodule
