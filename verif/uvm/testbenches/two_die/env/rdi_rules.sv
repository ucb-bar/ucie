// Rules for RDI, bound into each Physical Layer:
// - pl_error reports a wrong frame of Valid together with the data, and no data
//   may pass as good afterwards until the link has been through Retrain
// - Active is never left for Retrain without the stall handshake
// - pl_inband_pres is high from the end of the training until the link is down
// - Fatal error takes RDI to LinkError
//
// Data and its error belong to the divided receive clock, and all other
// signals to the control clock.
module rdi_rules (
  input logic       clock,
  input logic       reset,
  input logic       rx_clock,
  input logic [3:0] state_sts,
  input logic       pl_error,
  input logic       pl_valid,
  input logic       stall_req,
  input logic       stall_ack,
  input logic       present,
  input logic [4:0] ltsm_state,
  input logic       train_error
);
  import uvm_pkg::*;
  import fdi_agent_pkg::*;
  `include "uvm_macros.svh"

  localparam logic [4:0] RESET      = 5'h00;
  localparam logic [4:0] LINKINIT   = 5'h16;
  localparam logic [4:0] TRAINERROR = 5'h18;

  // Spec gives no time from the error to the state change, and none from
  // the end of the state to the end of the error
  localparam realtime    ERROR_LIMIT = 1us;

  logic [3:0]  old_sts = '0;

  // Number of entries to Active, and the entry in which the last pl_error
  // occurred
  int unsigned entries;
  int unsigned spoiled_in;

  // Values since the link became active
  bit          stalled;
  int unsigned errors;
  logic        was_present = 1'b0;
  logic        was_error   = 1'b0;

  // When pl_trainerror and the state last agreed
  realtime     agreed_at;
  bit          error_told;
  int unsigned offers;
  int unsigned fatal;

  always @(posedge clock) begin
    if (reset !== 1'b0) begin
      stalled <= 0;
      old_sts <= '0;
    end else begin
      old_sts <= state_sts;
      if (state_sts == FdiStateActive && old_sts != FdiStateActive) begin
        entries++;
        stalled <= 0;
      end
      if ((stall_req & stall_ack) === 1'b1) stalled <= 1;
      if (state_sts == FdiStateRetrain && old_sts == FdiStateActive && !stalled)
        `uvm_error("rdi_retrain_stall", $sformatf(
          "expected the stall handshake before Retrain, actual none in %m"))
    end
  end

  always @(posedge clock) begin
    if (reset !== 1'b0) begin
      was_present <= 1'b0;
      was_error   <= 1'b0;
    end else begin
      was_present <= present === 1'b1;
      was_error   <= train_error === 1'b1;
      if (present === 1'b1 && !was_present) begin
        offers++;
        if (ltsm_state != LINKINIT)
          `uvm_error("rdi_presence_early", $sformatf(
            "expected pl_inband_pres to rise after the training, got it in 0x%0h",
            ltsm_state))
      end
      if (present !== 1'b1 && was_present &&
          !(ltsm_state inside {RESET, TRAINERROR}))
        `uvm_error("rdi_presence_lost", $sformatf(
          "expected pl_inband_pres to stay while the link is up, it fell in 0x%0h",
          ltsm_state))
      if (state_sts == FdiStateActive && old_sts == FdiStateReset && !was_present)
        `uvm_error("rdi_active_early",
          "expected Active after Reset only with pl_inband_pres high")
      if (train_error === 1'b1 && !was_error) fatal++;
      if (train_error !== 1'b1 || state_sts == FdiStateLinkError) begin
        agreed_at  = $realtime;
        error_told = 0;
      end else if (!error_told && $realtime - agreed_at > ERROR_LIMIT) begin
        error_told = 1;
        `uvm_error("rdi_train_error", $sformatf(
          "expected LinkError with pl_trainerror, got it in 0x%0h", state_sts))
      end
      if (train_error !== 1'b1 && was_error && state_sts == FdiStateLinkError)
        `uvm_error("rdi_train_error_ends",
          "expected pl_trainerror to stay as long as LinkError")
    end
  end

  always @(posedge rx_clock) if (reset === 1'b0) begin
    if (pl_error === 1'b1) begin
      errors++;
      spoiled_in = entries;
      if (state_sts != FdiStateActive)
        `uvm_error("rdi_error_state", $sformatf(
          "expected pl_error in Active only, got it in 0x%0h in %m", state_sts))
    end else if (pl_valid === 1'b1 && spoiled_in == entries && entries > 0)
      `uvm_error("rdi_error_data", $sformatf({"expected no good data between ",
        "pl_error and the end of a Retrain, got some in state 0x%0h in %m"},
        state_sts))
  end

  final
    if (errors > 0)
      $display("[rdi_error] %s", $sformatf("%m sampled %0d words with pl_error",
        errors));

  final
    $display("[rdi_link] %s", $sformatf(
      "%m sampled %0d offers of a link and %0d fatal errors", offers, fatal));
endmodule

bind LogicalPhy rdi_rules u_rdi_rules (
  .clock       (clock),
  .reset       (reset),
  .rx_clock    (io_clkRst_rxDivClk),
  .state_sts   (io_rdi_plStateSts),
  .pl_error    (io_rdi_plError),
  .pl_valid    (io_rdi_plValid),
  .stall_req   (io_rdi_plStallReq),
  .stall_ack   (io_rdi_lpStallAck),
  .present     (io_rdi_plInbandPres),
  .ltsm_state  (io_status_currentState),
  .train_error (io_rdi_plTrainError)
);
