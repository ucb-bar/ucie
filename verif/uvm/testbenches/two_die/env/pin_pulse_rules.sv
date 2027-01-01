// Glitch rules, bound into each Physical Layer. The pins that switch a
// transmitter or a receiver on or off go directly to the drivers, so they have
// to be driven by a register. A pin decoded from the training state changes
// twice in the same time step when the state changes, which is a pulse in a
// netlist.
module pin_pulse_rules (
  input logic        reset,
  input logic [38:0] pins
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  logic [38:0] last_pins;
  logic [38:0] moved;
  realtime     moved_at;
  int unsigned moves;

  always @(pins) begin
    if ($realtime != moved_at) begin
      moved = '0;
      moves++;
    end
    if (reset === 1'b0 && (moved & (pins ^ last_pins)) !== '0)
      `uvm_error("pin_pulse", $sformatf(
        "expected each enable of a Lane to move once at a time, 0x%0h moved twice",
        moved & (pins ^ last_pins)))
    moved     = moved | (pins ^ last_pins);
    moved_at  = $realtime;
    last_pins = pins;
  end

  final
    $display("[pin_pulse] %s", $sformatf("%m sampled %0d changes of the enables",
                                     moves));
endmodule

bind LogicalPhy pin_pulse_rules u_pin_pulse (
  .reset (reset),
  .pins  ({
    io_analog_phy_rxTermEnable,
    io_analog_phy_lanes_mbTxClkEn, io_analog_phy_lanes_mbTxValidEn,
    io_analog_phy_lanes_mbTxTrackEn, io_analog_phy_lanes_mbRxClkEn,
    io_analog_phy_lanes_mbRxValidEn, io_analog_phy_lanes_mbRxTrackEn,
    io_analog_phy_lanes_mbTxDataEn_0, io_analog_phy_lanes_mbTxDataEn_1,
    io_analog_phy_lanes_mbTxDataEn_2, io_analog_phy_lanes_mbTxDataEn_3,
    io_analog_phy_lanes_mbTxDataEn_4, io_analog_phy_lanes_mbTxDataEn_5,
    io_analog_phy_lanes_mbTxDataEn_6, io_analog_phy_lanes_mbTxDataEn_7,
    io_analog_phy_lanes_mbTxDataEn_8, io_analog_phy_lanes_mbTxDataEn_9,
    io_analog_phy_lanes_mbTxDataEn_10, io_analog_phy_lanes_mbTxDataEn_11,
    io_analog_phy_lanes_mbTxDataEn_12, io_analog_phy_lanes_mbTxDataEn_13,
    io_analog_phy_lanes_mbTxDataEn_14, io_analog_phy_lanes_mbTxDataEn_15,
    io_analog_phy_lanes_mbRxDataEn_0, io_analog_phy_lanes_mbRxDataEn_1,
    io_analog_phy_lanes_mbRxDataEn_2, io_analog_phy_lanes_mbRxDataEn_3,
    io_analog_phy_lanes_mbRxDataEn_4, io_analog_phy_lanes_mbRxDataEn_5,
    io_analog_phy_lanes_mbRxDataEn_6, io_analog_phy_lanes_mbRxDataEn_7,
    io_analog_phy_lanes_mbRxDataEn_8, io_analog_phy_lanes_mbRxDataEn_9,
    io_analog_phy_lanes_mbRxDataEn_10, io_analog_phy_lanes_mbRxDataEn_11,
    io_analog_phy_lanes_mbRxDataEn_12, io_analog_phy_lanes_mbRxDataEn_13,
    io_analog_phy_lanes_mbRxDataEn_14, io_analog_phy_lanes_mbRxDataEn_15})
);
