// Register port inside the controller, in the clock of the registers. An
// answer reaches software some clocks later through the port of the die, so the
// value of a register is judged here. Bound into each controller.
interface reg_port_if #(
  parameter int ADDRESS_BITS = 22
) (
  input logic                    clock,
  input logic                    reset,
  input logic                    a_valid,
  input logic                    a_ready,
  input logic [2:0]              a_opcode,
  input logic [ADDRESS_BITS-1:0] a_address,
  input logic                    d_valid,
  input logic                    d_ready,
  input logic [63:0]             d_data,

  // States of RDI and FDI, which have the same clock
  input logic [3:0]              rdi_state,
  input logic [3:0]              fdi_state
);
  localparam logic [2:0] GET     = 3'h4;
  localparam logic [3:0] RETRAIN = 4'hB;

  // Register may have been read in any clock from the request to the first
  // clock of the answer. This controller answers in the clock of the request,
  // so it is a single clock. A read counts as one in Retrain only if Retrain
  // was present in all of these clocks.
  typedef struct {
    logic [ADDRESS_BITS-1:0] address;
    bit                      is_read;
    bit                      retrains;
    bit                      rdi_retrains;
  } access_t;

  access_t waiting [$];
  bit      answer_shown;

  // Last read, valid at the event
  logic [ADDRESS_BITS-1:0] address;
  logic [63:0]             data;

  // Retrain on RDI or FDI during the read, and on RDI alone
  bit   retrains;
  bit   rdi_retrains;
  event was_read;

  clocking cb @(posedge clock);
    default input #1step;
    input reset, a_valid, a_ready, a_opcode, a_address, d_valid, d_ready;
    input d_data, rdi_state, fdi_state;
  endclocking

  function automatic void look(ref access_t open);
    open.rdi_retrains &= cb.rdi_state === RETRAIN;
    open.retrains     &= cb.rdi_state === RETRAIN || cb.fdi_state === RETRAIN;
  endfunction

  // Answer can arrive in the clock of its request
  always @(cb) begin
    automatic bit      is_new = cb.a_valid === 1'b1 && cb.a_ready === 1'b1;
    automatic access_t coming = '{cb.a_address, cb.a_opcode === GET, 1, 1};
    if (cb.reset !== 1'b0) begin
      waiting.delete();
      answer_shown = 0;
    end else begin
      if (is_new && waiting.size() == 0) begin
        waiting.push_back(coming);
        is_new = 0;
      end
      foreach (waiting[i])
        if (i > 0 || !answer_shown) look(waiting[i]);
      answer_shown = cb.d_valid === 1'b1;
      if (answer_shown && cb.d_ready === 1'b1 && waiting.size() > 0) begin
        automatic access_t done = waiting.pop_front();
        answer_shown = 0;
        if (done.is_read) begin
          address      = done.address;
          data         = cb.d_data;
          retrains     = done.retrains;
          rdi_retrains = done.rdi_retrains;
          -> was_read;
        end
      end
      if (is_new) begin
        look(coming);
        waiting.push_back(coming);
      end
    end
  end
endinterface

bind UcieController reg_port_if u_reg_port (
  .clock     (asink.clock),
  .reset     (asink.reset),
  .a_valid   (asink.auto_out_a_valid),
  .a_ready   (asink.auto_out_a_ready),
  .a_opcode  (asink.auto_out_a_bits_opcode),
  .a_address (asink.auto_out_a_bits_address),
  .d_valid   (asink.auto_out_d_valid),
  .d_ready   (asink.auto_out_d_ready),
  .d_data    (asink.auto_out_d_bits_data),
  .rdi_state (ucieDigital_logicalPhy.io_rdi_plStateSts),
  .fdi_state (ucieDigital_d2dAdapter.io_fdi_plStateSts)
);
