// Helpers for assert_mbtrain_repair_width_left, on registers of the requester
module width_left_inv (
    input logic clk,
    input logic rst,
    input logic checking_off,
    input logic [3:0] state,
    input logic [3:0] step,
    input logic [2:0] lanes,
    input logic [2:0] lanes_left,
    input logic degrade_named,
    input logic [2:0] named_degrade,
    input logic repair_after_linkspeed,
    input logic [3:0] linkspeed,
    input logic [3:0] repair
);
  default clocking @(posedge clk); endclocking
  default disable iff (rst || checking_off);

  assert_width_left_clean_keeps_lanes: assert property (
      state == linkspeed && step inside {4'd5, 4'd6, 4'd8} |->
        lanes_left == lanes
  );

  assert_width_left_repair_has_lanes: assert property (
      state == linkspeed && step inside {4'd3, 4'd8} |-> lanes_left != '0
  );

  assert_width_left_named_degrade_has_lanes: assert property (
      state == repair && repair_after_linkspeed && degrade_named |-> named_degrade != '0
  );
endmodule
bind MBTrainView width_left_inv u_width_left (.clk, .rst, .checking_off(u_fv.checking_off),
  .state(dut.requester.currentState), .step(dut.requester.substateReg),
  .lanes(dut.requester.currLocalTxFunctionalLanes),
  .lanes_left(dut.requester.newTxFunctionalLanes),
  .degrade_named(dut.requester.degradeNamed), .named_degrade(dut.requester.heldDegrade),
  .repair_after_linkspeed(u_fv.repair_from_linkspeed), .linkspeed(4'(u_fv.LINKSPEED)),
  .repair(4'(u_fv.REPAIR)));
