// Switch of the Adapter's channel, between FDI above it and RDI below

bind SidebandSwitch sideband_switch_props #(
  .LAYER(sideband_packet_pkg::ID_ADAPTER)
) u_fv (
  .clk(clock), .rst(reset),
  .from_ready({io_lowerLayer_from_ready, io_currLayer_from_ready,
    io_upperLayer_from_ready}),
  .from_valid({io_lowerLayer_from_valid, io_currLayer_from_valid,
    io_upperLayer_from_valid}),
  .from_bits('{io_upperLayer_from_bits,
    io_currLayer_from_bits, io_lowerLayer_from_bits}),
  .to_ready({io_lowerLayer_to_ready, io_currLayer_to_ready,
    io_upperLayer_to_ready}),
  .to_valid({io_lowerLayer_to_valid, io_currLayer_to_valid,
    io_upperLayer_to_valid}),
  .to_bits('{io_upperLayer_to_bits,
    io_currLayer_to_bits, io_lowerLayer_to_bits}),
  .undeliverable({io_err_invalidRouteLower, io_err_invalidRouteCurr,
    io_err_invalidRouteUpper}),
  .for_curr_request(io_upperLayer_requestToCurr),
  .curr_from_upper(io_currLayer_toFromUpper));
