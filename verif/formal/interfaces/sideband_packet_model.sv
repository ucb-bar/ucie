// Gathers the 32 bit words of one config port into packets. In the cycle of
// the last word packet_done is 1 and packet holds the whole packet, with the
// data half 0 if the opcode has none.
module sideband_packet_decoder
  import sideband_packet_pkg::*;
#(
  // Packet with a bad control parity ends with its header. Its opcode can't
  // be trusted, so what follows without a gap is its data if the opcode has
  // some, and no data has to come. After an unknown opcode the next two words
  // are taken as its data, as no packet has more than those. Management Port
  // Messages without Data have none.
  parameter bit BAD_HEADER_ENDS_PACKET = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic cfg_vld,
  input logic [31:0] cfg,

  // First word of a packet is on the port
  output logic packet_start,

  // Packet has begun, isn't known to be bad and this isn't its first word
  output logic packet_open,

  // Header is whole in this cycle
  output logic header_done,
  output logic packet_done,
  output packet_t packet,
  output logic parity_error
);

  localparam int WORDS_NO_DATA = 2, WORDS_DATA = 4;

  logic [1:0] word;
  logic [4:0] op_held;
  packet_t held;

  // Remainder of a bad packet, where one can end with its header
  logic rest_q;
  wire rest = BAD_HEADER_ENDS_PACKET && rest_q;
  assign packet_open = word != '0 && !rest;
  assign packet_start = cfg_vld && word == '0;
  wire [4:0] op_now = word != '0 ? op_held : cfg[4:0];
  assign header_done = cfg_vld && !rest && word == 2'(WORDS_NO_DATA - 1);
  wire bad_header = BAD_HEADER_ENDS_PACKET && header_done &&
    !control_parity_good(packet);

  // Spec doesn't define the length of a bad packet. prove.tcl sets this wire
  // free for the rules that have to hold either way.
  wire data_follows = has_data(op_now) ||
    !is_known_opcode(op_now) && op_now != OP_MANAGEMENT;
  wire may_have_data = rest || (bad_header ? data_follows : has_data(op_now));
  wire [1:0] last_word = may_have_data ? 2'(WORDS_DATA - 1) :
    2'(WORDS_NO_DATA - 1);
  wire at_end = word == last_word;
  assign packet_done = cfg_vld && !rest && at_end || bad_header;
  assign packet = held | packet_t'(cfg) << {word, 5'b0};
  assign parity_error = packet_done && !parity_good(packet);

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      word <= '0;
      rest_q <= 1'b0;
      op_held <= '0;
      held <= '0;
    end else if (cfg_vld) begin
      word <= at_end ? '0 : word + 2'd1;
      rest_q <= (rest || bad_header) && !at_end;
      op_held <= op_now;
      held <= at_end ? '0 : packet;
    end else if (rest) begin
      word <= '0;
      rest_q <= 1'b0;
      held <= '0;
    end
  end

endmodule
