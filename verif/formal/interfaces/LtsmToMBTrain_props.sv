// What the LTSM promises MBTrainSM. link_training_sm asserts it and mbtrain
// assumes it. rst is the sub-state reset, held through RESET. in_mbtrain is
// high while the LTSM is in MBTRAIN, the only state that routes the sideband
// and test engines to the module.

module LtsmToMBTrain_props #(
  parameter bit LTSM_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic in_mbtrain,
  input logic start,
  // Training goes on. Once the LTSM gives it up, on a timeout, an error or a
  // TRAINERROR handshake, it takes no width from the module.
  input logic live,
  input logic done,
  input logic [3:0] state,
  input logic goto_valid,
  input logic [1:0] goto,
  input logic phy_in_retrain,
  input logic clear_retrain,
  input logic pause,
  input logic pause_resume,
  input logic [2:0] local_lanes,
  input logic [2:0] remote_lanes,
  input logic tx_width,
  input logic [2:0] new_local,
  input logic rx_width,
  input logic [2:0] new_remote,
  input logic [3:0] max_rate,
  input logic by8,
  // The software degrade target, which follows Runtime Link Test Control
  // and the current width
  input logic sw_valid,
  input logic [2:0] sw_degrade,
  input logic sb_rx_valid,
  input logic sb_tx_ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] GOTO_REPAIR = 2'd2;
  localparam logic [3:0] TO_PHYRETRAIN = 4'd13, TO_LINKINIT = 4'd14;

  // Set once MBTRAIN has started, once the module handed over to PHYRETRAIN
  // or LINKINIT, and once its resume message came
  logic ran, handed, resumed;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      ran <= 1'b0;
      handed <= 1'b0;
      resumed <= 1'b0;
    end else begin
      if (start) ran <= 1'b1;
      if (in_mbtrain && state inside {TO_PHYRETRAIN, TO_LINKINIT})
        handed <= 1'b1;
      else if (goto_valid) handed <= 1'b0;
      if (pause_resume) resumed <= 1'b1;
    end

  // Started only in MBTRAIN, and stopped on done. A timeout may stop it at
  // any time. It starts again only on a return from PHYRETRAIN.
  property p_start;
    (start |-> in_mbtrain) and (done |-> !start) and
    ($rose(start) |-> !ran || $past(goto_valid));
  endproperty
  // PHYRETRAIN sends it back, after a hand over, to a defined substate, and
  // that is the only way back into MBTRAIN once it has run
  property p_goto;
    (goto_valid |-> !in_mbtrain && handed && goto != 2'd3) and
    (goto_valid |=> in_mbtrain) and
    ($rose(in_mbtrain) && ran |-> $past(goto_valid));
  endproperty
  // PHY_IN_RETRAIN is set outside MBTRAIN and cleared only by the module.
  // The module reads it only in MBTRAIN, where a clear lands next cycle.
  property p_retrain_flag;
    ($rose(phy_in_retrain) |-> !in_mbtrain) and
    ($fell(phy_in_retrain) |-> $past(clear_retrain)) and
    (in_mbtrain && clear_retrain |=> !phy_in_retrain);
  endproperty
  // Once MBTRAIN has run the widths change only as the module writes them
  // in MBTRAIN, or back to the full Target Link Width on a return to REPAIR
  property p_local;
    ($past(in_mbtrain && tx_width && live) |->
       local_lanes == $past(new_local)) and
    (ran && !$past(in_mbtrain && tx_width && live) &&
     !$past(goto_valid && goto == GOTO_REPAIR) |-> $stable(local_lanes));
  endproperty
  property p_remote;
    ($past(in_mbtrain && rx_width && live) |->
       remote_lanes == $past(new_remote)) and
    (ran && !$past(in_mbtrain && rx_width && live) &&
     !$past(goto_valid && goto == GOTO_REPAIR) |-> $stable(remote_lanes));
  endproperty
  property p_restore;
    $past(goto_valid && goto == GOTO_REPAIR) |->
      local_lanes == remote_lanes &&
      (by8 ? local_lanes == 3'b011 : local_lanes inside {3'b011, 3'b001});
  endproperty
  // What MBINIT negotiated holds once MBTRAIN has run
  property p_param;
    ran |-> $stable({max_rate, by8});
  endproperty
  // At most 32 GT/s
  property p_rate_scope;
    max_rate <= 4'd5;
  endproperty
  // MBINIT leaves widths of the package, and the software target is one
  function automatic logic pkg_code(logic [2:0] code);
    return by8 ? code inside {3'b011, 3'b100, 3'b101}
               : code inside {3'b001, 3'b010, 3'b011};
  endfunction
  property p_entry_lanes;
    in_mbtrain && !ran |-> pkg_code(local_lanes) && pkg_code(remote_lanes);
  endproperty
  // Both Lane maps give one width as MBTRAIN first starts, as MBINIT
  // leaves them (mbinit assert_mil_width_match)
  function automatic logic [4:0] width_of(logic [2:0] code);
    case (code)
      3'b011: return by8 ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction
  property p_entry_width;
    in_mbtrain && !ran |-> width_of(local_lanes) == width_of(remote_lanes);
  endproperty
  property p_sw_target;
    sw_valid |-> pkg_code(sw_degrade);
  endproperty
  // Only MBTRAIN routes the sideband to the module
  property p_route;
    sb_rx_valid || sb_tx_ready |-> in_mbtrain;
  endproperty
  // Once the remote's resume message has come the pause is not asked for
  // again until reset
  property p_pause;
    resumed |-> !pause;
  endproperty

  if (LTSM_IS_DUT) begin : g_ltsm
    assert_lmt_start: assert property (p_start);
    assert_lmt_goto: assert property (p_goto);
    assert_lmt_retrain_flag: assert property (p_retrain_flag);
    assert_lmt_local: assert property (p_local);
    assert_lmt_remote: assert property (p_remote);
    assert_lmt_restore: assert property (p_restore);
    assert_lmt_param: assert property (p_param);
    assert_lmt_route: assert property (p_route);
    assert_lmt_pause: assert property (p_pause);
    assert_lmt_rate_scope: assert property (p_rate_scope);
    assert_lmt_entry_lanes: assert property (p_entry_lanes);
    assert_lmt_entry_width: assert property (p_entry_width);
    assert_lmt_sw_target: assert property (p_sw_target);
  end else begin : g_mbtrain
    assume_lmt_start: assume property (p_start);
    assume_lmt_goto: assume property (p_goto);
    assume_lmt_retrain_flag: assume property (p_retrain_flag);
    assume_lmt_local: assume property (p_local);
    assume_lmt_remote: assume property (p_remote);
    assume_lmt_restore: assume property (p_restore);
    assume_lmt_param: assume property (p_param);
    assume_lmt_route: assume property (p_route);
    assume_lmt_pause: assume property (p_pause);
    assume_lmt_rate_scope: assume property (p_rate_scope);
    assume_lmt_entry_lanes: assume property (p_entry_lanes);
    assume_lmt_entry_width: assume property (p_entry_width);
    assume_lmt_sw_target: assume property (p_sw_target);
  end

endmodule
