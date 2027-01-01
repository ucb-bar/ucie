// Bounds the time that an offered packet waits for the serializer. The
// channel's bound for the words of the training logic uses it.

bind SidebandLinkSerializerView sideband_link_serializer_props #(
  .SERIALIZER_IS_DUT(1'b1)) u_input (
  .clk, .rst, .packet_mode(ctrl_txMode), .valid(in_valid), .ready(in_ready),
  .bits(in_bits), .sending(ctrl_sending));
bind SidebandLinkSerializerView sideband_serializer_time_props #(
  .SERIALIZER_IS_DUT(1'b1)) u_time (
  .clk, .rst, .packet_mode(ctrl_txMode), .valid(in_valid), .ready(in_ready),
  .bits(in_bits), .sending(ctrl_sending), .wait_ui());
