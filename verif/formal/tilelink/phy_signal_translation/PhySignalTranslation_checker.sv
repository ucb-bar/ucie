// Checks how the controller's PHY boundary lands on the Chisel PHY. Words
// cross unchanged, except that the P clock lane's and Track's received words
// reach the controller through the clock repair detectors, and while the
// controller owns the PHY a disabled lane is tri-stated, Tx EQ follows the
// controller and the controller sets Rx termination (every leg, or the rate
// table's code), the last two unless PhyTest keeps them. Otherwise PhyTest's
// tile settings reach the tiles as set.

module PhySignalTranslation_checker
  import verif_cfg_pkg::*;
#(
  localparam int N = N_LANES,
  localparam int W = SER_RATIO,
  localparam int S = N_LANES + 4
) (
  input logic clk,
  input logic rst,
  input logic ctl_sel,
  input logic eq_from_phytest,
  input logic term_from_phytest,
  input logic term_from_rate_table,
  input logic [RES_W-1:0] term_code,
  input logic [N-1:0] tx_data_en,
  input logic tx_valid_en,
  input logic tx_track_en,
  input logic tx_clk_en,
  input logic idle_tx,
  input logic eq_en,
  input logic term_en,
  input logic pll_lock_in,
  input logic pll_lock_out,
  input logic [N*W-1:0] mb_tx_data,
  input logic [W-1:0] mb_tx_valid,
  input logic [W-1:0] mb_tx_trk,
  input logic [W-1:0] mb_tx_clkp,
  input logic [W-1:0] mb_tx_clkn,
  input logic [N*W-1:0] phy_tx_data,
  input logic [W-1:0] phy_tx_valid,
  input logic [W-1:0] phy_tx_track,
  input logic [W-1:0] phy_tx_clkp,
  input logic [W-1:0] phy_tx_clkn,
  input logic [N*W-1:0] phy_rx_data,
  input logic [W-1:0] phy_rx_valid,
  input logic [W-1:0] phy_rx_track,
  input logic [W-1:0] phy_rx_clkp,
  input logic [N*W-1:0] mb_rx_data,
  input logic [W-1:0] mb_rx_valid,
  input logic [W-1:0] mb_rx_trk,
  input logic [W-1:0] mb_rx_clkp,
  input logic [W-1:0] mb_rx_clkn,
  input logic rx_clk_from_txq_req_in,
  input logic rx_clk_from_txq_req_out,
  input logic rx_clk_from_txq_ack_in,
  input logic rx_clk_from_txq_ack_out,
  input logic [S*ENP_W-1:0] tx_enp_in,
  input logic [S*ENP_W-1:0] tx_enn_in,
  input logic [S*EQ_W-1:0] tx_enp_eq_in,
  input logic [S*EQ_W-1:0] tx_enn_eq_in,
  input logic [S*TX_REST_W-1:0] tx_rest_in,
  input logic [S*ENP_W-1:0] tx_enp_out,
  input logic [S*ENP_W-1:0] tx_enn_out,
  input logic [S*EQ_W-1:0] tx_enp_eq_out,
  input logic [S*EQ_W-1:0] tx_enn_eq_out,
  input logic [S*TX_REST_W-1:0] tx_rest_out,
  input logic [S*RES_W-1:0] rx_res_on_in,
  input logic [S*RX_REST_W-1:0] rx_rest_in,
  input logic [S*RES_W-1:0] rx_res_on_out,
  input logic [S*RX_REST_W-1:0] rx_rest_out
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Each tile's controller enable, in the PHY's lane order
  logic [S-1:0] tx_en;
  assign tx_en = {tx_clk_en, tx_clk_en, tx_track_en, tx_valid_en, tx_data_en};

  // ==========================================================================
  // Words
  // ==========================================================================
  assert_pst_tx_words: assert property (
    phy_tx_data == mb_tx_data && phy_tx_valid == mb_tx_valid &&
    phy_tx_track == mb_tx_trk && phy_tx_clkp == mb_tx_clkp &&
    phy_tx_clkn == mb_tx_clkn);
  assert_pst_rx_words: assert property (
    mb_rx_data == phy_rx_data && mb_rx_valid == phy_rx_valid);
  // REPAIRCLK judges the clock lanes and Track on what the remote actually
  // sent: a lane reads as the reference pattern only after its last two
  // words fit the pattern at some alignment, so a quiet lane never passes.
  // Both clock lanes come from the P lane, and a detected lane follows the
  // same phase.
  assert_pst_rx_clk_quiet: assert property (
    $past(phy_rx_clkp) == '0 && $past(phy_rx_clkp, 2) == '0 |->
      mb_rx_clkp == '0);
  assert_pst_rx_trk_quiet: assert property (
    $past(phy_rx_track) == '0 && $past(phy_rx_track, 2) == '0 |->
      mb_rx_trk == '0);
  assert_pst_rx_clkn: assert property (mb_rx_clkn == mb_rx_clkp);
  assert_pst_rx_ref_phase: assert property (
    mb_rx_clkp != '0 && mb_rx_trk != '0 |-> mb_rx_trk == mb_rx_clkp);
  cover_pst_rx_clk_detected: cover property (mb_rx_clkp != '0);
  cover_pst_rx_trk_detected: cover property (mb_rx_trk != '0);
  // The REPAIRCLK clock-detect handshake passes through
  assert_pst_rx_clk_req: assert property (
    rx_clk_from_txq_req_out == rx_clk_from_txq_req_in);
  assert_pst_rx_clk_ack: assert property (
    rx_clk_from_txq_ack_out == rx_clk_from_txq_ack_in);
  assert_pst_pll_lock: assert property (pll_lock_out == pll_lock_in);

  // ==========================================================================
  // Tile controls
  // ==========================================================================
  // Timing, delay and bit order are PhyTest's alone
  assert_pst_tx_rest: assert property (tx_rest_out == tx_rest_in);
  assert_pst_rx_rest: assert property (rx_rest_out == rx_rest_in);

  // PhyTest's settings stand when it owns the PHY
  assert_pst_tx_tester: assert property (
    !ctl_sel |->
      tx_enp_out == tx_enp_in && tx_enn_out == tx_enn_in &&
      tx_enp_eq_out == tx_enp_eq_in && tx_enn_eq_out == tx_enn_eq_in);
  assert_pst_rx_term_tester: assert property (
    !ctl_sel |-> rx_res_on_out == rx_res_on_in);

  for (genvar i = 0; i < S; i++) begin : g_lane
    logic [ENP_W-1:0] enp_i, enn_i, enp_o, enn_o;
    logic [EQ_W-1:0] enp_eq_i, enn_eq_i, enp_eq_o, enn_eq_o;
    assign enp_i = tx_enp_in[i*ENP_W +: ENP_W];
    assign enn_i = tx_enn_in[i*ENP_W +: ENP_W];
    assign enp_o = tx_enp_out[i*ENP_W +: ENP_W];
    assign enn_o = tx_enn_out[i*ENP_W +: ENP_W];
    assign enp_eq_i = tx_enp_eq_in[i*EQ_W +: EQ_W];
    assign enn_eq_i = tx_enn_eq_in[i*EQ_W +: EQ_W];
    assign enp_eq_o = tx_enp_eq_out[i*EQ_W +: EQ_W];
    assign enn_eq_o = tx_enn_eq_out[i*EQ_W +: EQ_W];

    // A lane the controller disables is tri-stated, every driver and EQ segment
    // off. ENP_EQ is active low.
    assert_pst_tx_off: assert property (
      ctl_sel && !tx_en[i] |->
        enp_o == '0 && enn_o == '0 && enp_eq_o == '1 && enn_eq_o == '0);
    // An enabled lane drives at PhyTest's strength, in electrical idle too,
    // since idle holds the lanes low with the Transmitters enabled
    assert_pst_tx_drive: assert property (
      ctl_sel && tx_en[i] |-> enp_o == enp_i && enn_o == enn_i);
    // Tx EQ only when the controller enables it, or as PhyTest set it when
    // PhyTest keeps it
    assert_pst_tx_eq_on: assert property (
      ctl_sel && tx_en[i] && (eq_en || eq_from_phytest) |->
        enp_eq_o == enp_eq_i && enn_eq_o == enn_eq_i);
    assert_pst_tx_eq_off: assert property (
      ctl_sel && tx_en[i] && !eq_en && !eq_from_phytest |->
        enp_eq_o == '1 && enn_eq_o == '0);
  end

  // While selected, the controller sets Rx termination as Rx Termination
  // Status says, unless PhyTest keeps it: a terminated lane takes every leg,
  // or the rate table's code with `term_from_rate_table`; an unterminated
  // lane none
  logic [RES_W-1:0] term_legs;
  assign term_legs = term_from_rate_table ? term_code : '1;
  assert_pst_rx_term: assert property (
    ctl_sel && !term_from_phytest |->
      rx_res_on_out == (term_en ? {S{term_legs}} : '0));
  cover_pst_rx_term_table: cover property (
    ctl_sel && !term_from_phytest && term_en && term_from_rate_table &&
      term_code != '0 && term_code != '1);
  cover_pst_rx_term_table_off: cover property (
    ctl_sel && !term_from_phytest && !term_en && term_from_rate_table &&
      term_code != '0);
  assert_pst_rx_term_phytest: assert property (
    ctl_sel && term_from_phytest |-> rx_res_on_out == rx_res_on_in);
  cover_pst_rx_term_off: cover property (
    ctl_sel && !term_from_phytest && !term_en &&
      rx_res_on_in[RES_W-1:0] != '0);
  cover_pst_rx_term_on: cover property (
    ctl_sel && !term_from_phytest && term_en &&
      rx_res_on_in[RES_W-1:0] == '0);
  cover_pst_eq_phytest: cover property (
    ctl_sel && eq_from_phytest && !eq_en && tx_data_en[0] &&
      tx_enn_eq_in[EQ_W-1:0] != '0);

  cover_pst_idle_driven: cover property (
    ctl_sel && idle_tx && tx_data_en[0] && tx_enp_in[ENP_W-1:0] != '0);
  cover_pst_lane_off: cover property (
    ctl_sel && !tx_data_en[0] && tx_data_en[1]);

endmodule

bind PhySignalTranslationView PhySignalTranslation_checker u_checker (.*);
