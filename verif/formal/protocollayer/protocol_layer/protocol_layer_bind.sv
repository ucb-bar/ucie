// Binds the checker to the build with one clock, which has no transmit and
// receive clock ports

bind ProtocolLayerView protocol_layer_fv u_fv (
  .tx_clk(clk), .rx_clk(clk), .tracked_tag(), .start_tracking_tx(),
  .start_tracking_rx(),
  .start_tracking_error(), .*);
