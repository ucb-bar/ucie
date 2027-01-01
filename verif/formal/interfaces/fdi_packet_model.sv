// Reassembles the phases on lp_cfg or pl_cfg into packets, low bits first. The
// opcode in the first phase gives the number of phases. If the control parity
// is wrong the opcode cannot be trusted, and a reserved opcode does not give a
// number. Without `RESUMES_AFTER_BAD_HEADER` the model ends such a packet with
// its header and resumes after a gap.

module fdi_packet_model
  import spec_fdi_pkg::*;
#(
  parameter int NC = 32,
  parameter bit BAD_HEADER_ENDS_PACKET = 1'b0,

  // Any packet but a good completion ends with its header
  parameter bit ONLY_COMPLETIONS = 1'b0,

  // After a bad header, phases without a gap are its data, if the opcode has
  // data, followed by the next packet. After an unknown opcode the next two
  // words are taken as its data, as no packet has more than those. The table
  // of opcodes also has a management message without data.
  parameter bit RESUMES_AFTER_BAD_HEADER = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic cfg_vld,
  input logic [NC-1:0] cfg,

  // This cycle carries the first or the last phase
  output logic first,
  output logic last,

  // Header is complete in this cycle
  output logic header_done,

  // Packet has started and has not ended
  output logic packet_in_progress,
  output logic [4:0] opcode,

  // Complete in the cycle of the last phase
  output header_t header,
  output logic [63:0] data
);

  localparam int HEADER_PHASES = HEADER_BITS / NC;
  localparam int PACKET_PHASES = PACKET_BITS / NC;
  localparam int PHASE_WIDTH = $clog2(PACKET_PHASES);

  logic ignore_phases, bad_header;
  logic [PHASE_WIDTH-1:0] phase;
  logic [PACKET_PHASES-1:0][NC-1:0] packet, packet_q;

  assign first = cfg_vld && !ignore_phases && phase == '0;
  assign packet_in_progress = !ignore_phases && phase != '0;
  assign opcode = first ? cfg[4:0] : packet_q[0][4:0];
  assign header_done = cfg_vld && !ignore_phases &&
    phase == PHASE_WIDTH'(HEADER_PHASES - 1);
  wire parity_good = control_parity_good(header);
  assign bad_header = header_done && (BAD_HEADER_ENDS_PACKET && !parity_good ||
    ONLY_COMPLETIONS && !(parity_good && is_completion(opcode)));
  wire may_have_data = sideband_packet_pkg::has_data(opcode) ||
    !sideband_packet_pkg::is_known_opcode(opcode) &&
    opcode != sideband_packet_pkg::OP_MANAGEMENT;
  wire ignored_data_ends = RESUMES_AFTER_BAD_HEADER && phase == PHASE_WIDTH'(PACKET_PHASES - 1);
  assign last = bad_header || cfg_vld && !ignore_phases && phase == PHASE_WIDTH'(
    (has_data(opcode) ? PACKET_PHASES : HEADER_PHASES) - 1);

  // Phases that never arrived read as 0
  always_comb begin
    packet = first ? '0 : packet_q;
    if (cfg_vld) packet[phase] = cfg;
  end
  assign {data, header} = packet;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      ignore_phases <= 1'b0;
      phase <= '0;
      packet_q <= '0;
    end else begin
      ignore_phases <= bad_header && !(RESUMES_AFTER_BAD_HEADER && !may_have_data) ||
        ignore_phases && cfg_vld && !ignored_data_ends;
      if (cfg_vld && !ignore_phases) begin
        phase <= last ? '0 : phase + PHASE_WIDTH'(1);
        packet_q <= packet;
      end

      // Remaining position in the data
      if (RESUMES_AFTER_BAD_HEADER && bad_header && may_have_data) begin
        phase <= PHASE_WIDTH'(HEADER_PHASES);
      end else if (RESUMES_AFTER_BAD_HEADER && ignore_phases) begin
        phase <= cfg_vld && !ignored_data_ends ? phase + PHASE_WIDTH'(1) : '0;
      end
    end
  end

endmodule
