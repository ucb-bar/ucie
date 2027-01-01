// Checks the path of the Adapter's own messages through the sideband queue to
// RDI. parity_negotiation and adapter_exchange assume all of these rules.

module adapter_flit_gates_queue_props
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic link_over,

  // Messages from the Adapter to the sideband
  input logic valid,
  input logic ready,
  input logic [127:0] packet,

  // Message that has left on RDI, the next one to leave, and the presence
  // of RDI
  input logic left,
  input logic [63:0] left_header,
  input logic next,
  input logic [63:0] next_header,
  input logic present,

  // Next message is removed without being sent
  input logic drop
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int REQ = 0, ACK = 1, NAK = 2, CAPS = 3, KINDS = 4;
  function automatic logic [KINDS-1:0] kind(input logic [127:0] p);
    kind[REQ] = is_msg(packet_t'(p), CODE_PARITY_REQ, 8'h00);
    kind[ACK] = is_msg(packet_t'(p), CODE_PARITY_RSP, SUB_PARITY_ACK);
    kind[NAK] = is_msg(packet_t'(p), CODE_PARITY_RSP, SUB_PARITY_NAK);
    kind[CAPS] = is_msg_64(packet_t'(p), CODE_ADV_CAP, SUB_CAP_ADAPTER);
  endfunction
  wire [KINDS-1:0] goes_in = valid && ready ? kind(packet) : '0;
  wire [KINDS-1:0] goes_out = left ? kind(128'(left_header)) : '0;
  wire [KINDS-1:0] is_next = next ? kind(128'(next_header)) : '0;
  wire [KINDS-1:0] taken_out = drop ? is_next : '0;

  // Queue holds each kind of message at most once
  logic [KINDS-1:0] queued;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      queued <= '0;
    end else begin
      queued <= goes_in |
        (queued & ~goes_out & ~taken_out & {KINDS{present}});
    end
  end

  assert_flit_gates_message_kind_queued_once: assert property (
      (goes_in & queued & ~goes_out) == '0
  );

  // Message in flight as RDI goes down is reported some clocks later, after
  // the time of a packet and of the registers behind its last beat. The number
  // holds for a sideband of 32 bits, and a narrower one needs more clocks.
  localparam int ON_ITS_WAY = 8;
  logic [ON_ITS_WAY-1:0] ended;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) ended <= '0;
    else ended <= {ended[ON_ITS_WAY-2:0], !present};
  end
  wire stands = present && ended == '0;

  assert_flit_gates_sent_message_was_queued: assert property (
      stands |-> (goes_out & ~queued) == '0
  );

  assert_flit_gates_sent_parity_message_was_queued: assert property (
      present && !link_over |-> (goes_out[NAK:REQ] & ~queued[NAK:REQ]) == '0
  );

  assert_flit_gates_next_message_was_queued: assert property (
      present |-> (is_next & ~queued) == '0
  );

  assert_flit_gates_sent_message_is_not_next: assert property (
      (goes_out & queued & is_next) == '0
  );

  // RDI returns only after the last Link has ended
  assert_flit_gates_rdi_absent_until_link_over: assert property (
      !present && !link_over |=> !present || link_over
  );

  assert_flit_gates_link_end_empties_parity_messages: assert property (
      $fell(link_over) |-> queued[NAK:REQ] == '0
  );

  cover_flit_gates_parity_request_sent: cover property (goes_out[REQ]);

  cover_flit_gates_capabilities_sent: cover property (goes_out[CAPS]);

endmodule

bind D2DAdapterView adapter_flit_gates_queue_props u_queue (
  .clk, .rst(dom_rst), .link_over(dut.linkManager.parity.io_linkOver),
  .valid(dut.linkManager.io_sb_snd_valid),
  .ready(dut.linkManager.io_sb_rdy),
  .packet(dut.linkManager.io_sb_snd_bits),
  .left(dut.linkManager.io_sb_left_valid),
  .left_header(dut.linkManager.io_sb_left_bits),
  .next(dut.linkManager.io_sb_next_valid),
  .next_header(dut.linkManager.io_sb_next_bits),
  .present(rdi_plInbandPres),
  .drop(dut.linkManager.io_sb_drop));
