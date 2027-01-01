// Fixed walks of the remote, for covers that are too deep for a free search.
// prove.tcl holds the inputs to one walk in a task of its own. That only
// narrows the inputs, so what is reached there is reachable. No check uses this
// module.

module sideband_link_walk_model
  import sideband_packet_pkg::*;
(
  input logic rx_clk,
  input logic rst,
  input logic rx_en,
  input logic rx_en_in,

  // Free, and held to one walk by the task
  input logic [3:0] walk,

  // Inputs of the target in this walk
  output logic next_strobe,
  output logic next_data,
  output logic packet_mode_next,
  output logic remote_stops_in_word,
  output logic remote_restarts
);

  // RESTART_GAP_UI is longer than the remote's 1024 cycles in RESET, and
  // LATE_GAP_UI longer than half of them
  localparam logic [10:0] MIN_GAP_UI = 11'd32, LATE_GAP_UI = 11'd620, RESTART_GAP_UI = 11'd1060;

  function automatic logic [63:0] add_control_parity(logic [63:0] bits);
    add_control_parity = bits;
    add_control_parity[CP_BIT] = ^bits[CP_BIT-1:0];
  endfunction
  function automatic logic [63:0] build_header(opcode_t packet_opcode, logic [2:0] destination);
    build_header = '0;
    build_header[4:0] = packet_opcode;
    build_header[31:29] = 3'b010;
    build_header[58:56] = destination;
    build_header = add_control_parity(build_header);
  endfunction
  localparam logic [63:0] MESSAGE_WITH_DATA = build_header(OP_MESSAGE_64, ID_REMOTE_PHY);
  localparam logic [63:0] MESSAGE_WITHOUT_DATA = build_header(OP_MESSAGE, ID_REMOTE_PHY);
  localparam logic [63:0] ADAPTER_MESSAGE = build_header(OP_MESSAGE, ID_REMOTE_ADAPTER);
  localparam logic [63:0] MESSAGE_WITH_BAD_PARITY = MESSAGE_WITHOUT_DATA ^ (64'b1 << CP_BIT);
  localparam logic [63:0] RESERVED_OPCODE_HEADER = build_header(5'b11101, ID_REMOTE_PHY);
  localparam logic [63:0] DATA_WORD = 64'hc35a_0f1e_96a5_7788;

  // Word, how many of its UI are sent, and the gap after it
  typedef struct packed {
    logic [63:0] bits;
    logic [6:0] ui_count;
    logic [10:0] gap_ui;
  } walk_step_t;
  localparam walk_step_t FIRST_STEP = '{SBINIT_PATTERN, 7'd64, MIN_GAP_UI};
  localparam walk_step_t LAST_STEP = '{MESSAGE_WITHOUT_DATA, 7'd64, MIN_GAP_UI};

  // This walk brings each bit of a packet at both values into both entries of
  // the queue, for the coverage of the data. Two packets in a row are the same,
  // as they go to one entry each.
  localparam logic [3:0] EVERY_BIT_WALK = 4'd13;

  // Packets without a pause, each with a different number
  localparam logic [3:0] NUMBERED_PACKETS_WALK = 4'd14;
  localparam opcode_t DATA_OPCODE = OP_MESSAGE_64, NO_DATA_OPCODE = 5'h04;
  logic [3:0] packet_count;
  logic is_data_word;

  // Two packets with data and two without, in turn. Per pair the payload is all
  // ones, then zeros twice, then ones
  wire packet_has_no_data = packet_count[1];
  wire payload_is_all_ones = packet_count[1] == packet_count[2];
  logic [63:0] header_with_payload;
  always_comb begin
    header_with_payload = {64{payload_is_all_ones}};
    header_with_payload[4:0] = packet_has_no_data ? NO_DATA_OPCODE : DATA_OPCODE;
    header_with_payload = add_control_parity(header_with_payload);
  end

  logic [2:0] word_count;
  walk_step_t current_step;
  always_comb begin
    current_step = LAST_STEP;
    if (word_count == 0) current_step = FIRST_STEP;
    else if (walk == EVERY_BIT_WALK) begin
      current_step =
        '{is_data_word ? {64{payload_is_all_ones}} : header_with_payload, 7'd64, MIN_GAP_UI};
    end else if (walk == NUMBERED_PACKETS_WALK) begin
      current_step =
        '{add_control_parity(MESSAGE_WITHOUT_DATA | 64'(word_count) << 40), 7'd64, MIN_GAP_UI};
    end else begin
      unique case ({walk, word_count})

        // Packets of both lengths
        {4'd0, 3'd1}: current_step = '{MESSAGE_WITH_DATA, 7'd64, MIN_GAP_UI};
        {4'd0, 3'd2}: current_step = '{DATA_WORD, 7'd64, MIN_GAP_UI};

        // Two headers with a wrong CP
        {4'd1, 3'd1}: current_step = '{MESSAGE_WITH_BAD_PARITY, 7'd64, MIN_GAP_UI};
        {4'd1, 3'd2}: current_step = '{MESSAGE_WITH_BAD_PARITY, 7'd64, MIN_GAP_UI};

        // Header with a wrong CP, then a message for the Adapter
        {4'd2, 3'd1}: current_step = '{MESSAGE_WITH_BAD_PARITY, 7'd64, MIN_GAP_UI};
        {4'd2, 3'd2}: current_step = '{ADAPTER_MESSAGE, 7'd64, MIN_GAP_UI};

        // Header with a wrong CP, then a word that is cut
        {4'd3, 3'd1}: current_step = '{MESSAGE_WITH_BAD_PARITY, 7'd64, MIN_GAP_UI};
        {4'd3, 3'd2}: current_step = '{MESSAGE_WITHOUT_DATA, 7'd20, RESTART_GAP_UI};

        // SBINIT pattern in PACKET mode
        {4'd4, 3'd1}: current_step = '{SBINIT_PATTERN, 7'd64, MIN_GAP_UI};
        {4'd4, 3'd2}: current_step = '{SBINIT_PATTERN, 7'd64, MIN_GAP_UI};

        // Header that is cut
        {4'd5, 3'd1}: current_step = '{MESSAGE_WITH_DATA, 7'd20, RESTART_GAP_UI};

        // Data word that is cut
        {4'd6, 3'd1}: current_step = '{MESSAGE_WITH_DATA, 7'd64, MIN_GAP_UI};
        {4'd6, 3'd2}: current_step = '{DATA_WORD, 7'd20, RESTART_GAP_UI};

        // Header whose remote is reset before the data
        {4'd7, 3'd1}: current_step = '{MESSAGE_WITH_DATA, 7'd64, RESTART_GAP_UI};
        {4'd7, 3'd2}: current_step = '{SBINIT_PATTERN, 7'd64, MIN_GAP_UI};

        // Data that arrives late
        {4'd8, 3'd1}: current_step = '{MESSAGE_WITH_DATA, 7'd64, LATE_GAP_UI};
        {4'd8, 3'd2}: current_step = '{DATA_WORD, 7'd64, MIN_GAP_UI};

        // RAW word that is cut
        {4'd9, 3'd1}: current_step = '{MESSAGE_WITHOUT_DATA, 7'd20, RESTART_GAP_UI};

        // Two messages for the Adapter, then a header with a wrong CP and
        // another such message
        {4'd15, 3'd1}: current_step = '{ADAPTER_MESSAGE, 7'd64, MIN_GAP_UI};
        {4'd15, 3'd2}: current_step = '{ADAPTER_MESSAGE, 7'd64, MIN_GAP_UI};
        {4'd15, 3'd3}: current_step = '{MESSAGE_WITH_BAD_PARITY, 7'd64, MIN_GAP_UI};
        {4'd15, 3'd4}: current_step = '{ADAPTER_MESSAGE, 7'd64, MIN_GAP_UI};

        // SBINIT pattern that is cut
        {4'd10, 3'd1}: current_step = '{SBINIT_PATTERN, 7'd20, RESTART_GAP_UI};

        // Header with a reserved opcode and a good CP
        {4'd12, 3'd1}: current_step = '{RESERVED_OPCODE_HEADER, 7'd64, MIN_GAP_UI};

        // Two headers that are cut, one right after the other
        {4'd11, 3'd1}: current_step = '{MESSAGE_WITH_DATA, 7'd20, RESTART_GAP_UI};
        {4'd11, 3'd2}: current_step = '{MESSAGE_WITH_DATA, 7'd20, RESTART_GAP_UI};
        default: ;
      endcase
    end
  end

  logic [10:0] ui_since_strobe_change, gap_ui;
  assign next_strobe =
    rx_en ? ui_since_strobe_change < 11'(current_step.ui_count) - 11'd1 :
      ui_since_strobe_change >= gap_ui - 11'd1;
  wire [5:0] next_bit_index = rx_en ? ui_since_strobe_change[5:0] + 6'd1 : 6'd0;
  assign next_data = next_strobe && current_step.bits[next_bit_index];
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      ui_since_strobe_change <= '0;
      gap_ui <= MIN_GAP_UI;
      word_count <= '0;
      packet_count <= '0;
      is_data_word <= 1'b0;
    end else begin
      ui_since_strobe_change <=
        rx_en_in != rx_en ? '0 : ui_since_strobe_change + 11'(ui_since_strobe_change != '1);
      if (rx_en && !rx_en_in) begin
        gap_ui <= current_step.gap_ui;
        word_count <= word_count + 3'(word_count != '1);
        if (word_count != 0) begin
          is_data_word <= !is_data_word && !packet_has_no_data;
          packet_count <= packet_count + 4'(is_data_word || packet_has_no_data);
        end
      end
    end
  end

  assign remote_stops_in_word = current_step.ui_count != 7'd64;
  assign remote_restarts = walk == 4'd7 && word_count == 3'd2 && !rx_en;
  assign packet_mode_next = walk != 4'd9 || word_count >= 3'd2;

endmodule
