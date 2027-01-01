// The two signals that guard the chip's receive queue arrive at its pins, as
// rdi_controller and ucie_rx_queue assume them to be

module receive_queue_pins_fv (
  input logic clk,
  input logic rst,
  input logic controller_rst,
  input logic [3:0] rdi_state_sts,
  input logic phy_rx_drop,
  input logic pin_rx_drop,
  input logic pin_rx_clear
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst || controller_rst);

  localparam logic [3:0] LINKERROR = 4'ha;

  assert_receive_queue_pins_drop_matches: assert property (pin_rx_drop == phy_rx_drop);

  assert_receive_queue_pins_clear_in_linkerror: assert property (
      !$past(rst || controller_rst) |->
        pin_rx_clear == $past(rdi_state_sts == LINKERROR)
  );

endmodule

bind ChipControllerView receive_queue_pins_fv u_queue_pins (
  .clk,
  .rst,
  .controller_rst(controller.ucieDigital_logicalPhy.reset),
  .rdi_state_sts(controller.ucieDigital_logicalPhy.io_rdi_plStateSts),
  .phy_rx_drop(controller.ucieDigital_logicalPhy.io_rxDrop),
  .pin_rx_drop(controller.io_chipFacingIo_rxDrop),
  .pin_rx_clear(controller.io_chipFacingIo_rxClear)
);
