// Switch of the Protocol Layer's channel, which has only FDI below it

bind SidebandSwitch sideband_switch_props #(
  .LAYER(sideband_packet_pkg::ID_PROTOCOL)
) u_fv (
  .clk(clock), .rst(reset),
  .from_ready({io_lowerLayer_from_ready, io_currLayer_from_ready,
    1'b0}),
  .from_valid({io_lowerLayer_from_valid, io_currLayer_from_valid,
    1'b0}),
  .from_bits('{128'b0,
    io_currLayer_from_bits, io_lowerLayer_from_bits}),
  .to_ready({io_lowerLayer_to_ready, io_currLayer_to_ready,
    1'b0}),
  .to_valid({io_lowerLayer_to_valid, io_currLayer_to_valid,
    1'b0}),
  .to_bits('{128'b0,
    io_currLayer_to_bits, io_lowerLayer_to_bits}),
  .undeliverable({1'b0, io_err_invalidRouteCurr, 1'b0}));
