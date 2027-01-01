// Reference model of the spec's parity between flits, for one direction. The
// parity follows every 256 x 256 bytes of data for each 64 bytes of parity. Bit
// 0 of parity byte X is the parity of all bits of the bytes X, X plus the size
// of the parity and so on. The model tracks the bytes of one bit of the parity
// log, chosen by the proof.

module link_parity_model #(
  parameter int N_BYTES = 64,
  localparam int PLACES = 4
) (
  input logic clk,
  input logic rst,
  input logic on,
  input logic [2:0] inserts,

  // One beat is transferred on RDI
  input logic beat,
  input logic [8*N_BYTES-1:0] data,

  // The bit of the log
  input logic [5:0] lane,
  output logic is_parity,

  // Parity bytes `lane`, `lane` plus 64 and so on that lie in this beat, with
  // their byte in it and the parity so far
  output logic [PLACES-1:0] here,
  output logic [PLACES-1:0][7:0] at,
  output logic [PLACES-1:0] parity,

  // Data or parity bytes transferred so far
  output logic [18:0] sent
);

  localparam int UNIT = 64;
  wire [18:0] size = 19'(UNIT) << inserts;
  wire [18:0] after = is_parity ? size : 19'(256 * 256) << inserts;
  wire [18:0] place = sent & (size - 19'd1);
  for (genvar k = 0; k < PLACES; k++) begin : g_byte
    wire [18:0] column = 19'(lane) + 19'(UNIT * k);
    assign here[k] = column < size && column >= place &&
      column < place + 19'(N_BYTES);
    assign at[k] = 8'(column - place);
    always_ff @(posedge clk or posedge rst) begin
      if (rst) parity[k] <= 1'b0;
      else if (!on || beat && is_parity && sent + 19'(N_BYTES) == after) begin
        parity[k] <= 1'b0;
      end else if (beat && !is_parity && here[k]) begin
        parity[k] <= parity[k] ^ ^data[8*at[k] +: 8];
      end
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {is_parity, sent} <= '0;
    else if (!on) {is_parity, sent} <= '0;
    else if (beat) begin
      sent <= sent + 19'(N_BYTES) == after ? '0 : sent + 19'(N_BYTES);
      is_parity <= is_parity ^ (sent + 19'(N_BYTES) == after);
    end
  end

endmodule
