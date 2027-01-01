// State pins between an Adapter and its Protocol Layer. The interface only
// observes until an agent requests a state. It logs each state change of FDI
// with the stall around it, as a Protocol Layer that ends one stall slowly
// delays the next.
interface fdi_if (
  input logic       clock,
  input logic       reset,
  input logic [3:0] state_req,
  input logic [3:0] state_sts,
  input logic       stall_req,
  input logic       stall_ack,

  // Received data and its error use the divided receive clock
  input logic       rx_clock,
  input logic       pl_error
);
  import uvm_pkg::*;
  import fdi_agent_pkg::*;
  `include "uvm_macros.svh"

  // Delays the Protocol Layer's answers and closes its receiver first
  bit         keeps_open;
  always @(keeps_open)
    if (keeps_open) force D2DAdapter.io_fdi_lpRxActiveSts = 1'b1;
    else release D2DAdapter.io_fdi_lpRxActiveSts;

  // Also delays the opening of the receiver. An Adapter may request the
  // receiver again in the first clock of a Retrain, so a test sets this bit
  // before the Retrain, and the pins show when the receiver can stay closed.
  bit close_in_retrain;
  bit keeps_closed;
  always @(posedge clock)
    if (!close_in_retrain) keeps_closed <= 1'b0;
    else if (state_sts === FdiStateRetrain &&
             D2DAdapter.io_fdi_lpRxActiveSts === 1'b0)
      keeps_closed <= 1'b1;
  always @(keeps_closed)
    if (keeps_closed) force D2DAdapter.io_fdi_lpRxActiveSts = 1'b0;
    else release D2DAdapter.io_fdi_lpRxActiveSts;

  // Delays the release of a stall acknowledge that was already given
  bit keeps_stall;
  bit stall_kept;
  always @(posedge clock)
    if (!keeps_stall) stall_kept <= 1'b0;
    else if (stall_ack === 1'b1) stall_kept <= 1'b1;
  always @(stall_kept)
    if (stall_kept) force D2DAdapter.io_fdi_lpStallAck = 1'b1;
    else release D2DAdapter.io_fdi_lpStallAck;

  // LinkError may be requested in any clock cycle
  bit         raises_error;
  always @(raises_error)
    if (raises_error) force D2DAdapter.io_fdi_lpLinkError = 1'b1;
    else release D2DAdapter.io_fdi_lpLinkError;
  wire        error_pin = D2DAdapter.io_fdi_lpLinkError;

  bit         asking;
  logic [3:0] wanted;

  logic [3:0] old_sts  = '0;
  logic       in_stall = 1'b0;
  realtime    last_move;
  realtime    moved_at [$];
  realtime    stall_start;
  realtime    longest_stall;

  // Time at which Active ended, and start of the stall before it, if there was
  // one
  realtime     left_active;
  realtime     last_words;
  int unsigned moves;

  // Words that were marked as bad to the Protocol Layer
  int unsigned errors;

  function automatic bit moved_between(realtime from, realtime end_time);
    for (int i = moved_at.size() - 1; i >= 0 && moved_at[i] >= from; i--)
      if (moved_at[i] <= end_time) return 1;
    return 0;
  endfunction

  function automatic string name_of(logic [3:0] state);
    fdi_state_e known;
    if ($cast(known, state)) return known.name();
    return $sformatf("state %h", state);
  endfunction

  always @(posedge rx_clock) if (pl_error === 1'b1) errors++;

  always @(posedge clock) begin
    if ((stall_req | stall_ack) === 1'b1 && !in_stall) stall_start = $realtime;
    if ((stall_req | stall_ack) === 1'b0 && in_stall &&
        $realtime - stall_start > longest_stall)
      longest_stall = $realtime - stall_start;
    in_stall = (stall_req | stall_ack) === 1'b1;
    if (state_sts !== old_sts && !$isunknown(state_sts)) begin
      `uvm_info("fdi_move", $sformatf(
        "%m %s to %s, %0.1f ns after the last move, %s",
        name_of(old_sts), name_of(state_sts),
        ($realtime - last_move) / 1ns, in_stall ? $sformatf(
        "%0.1f ns into a stall", ($realtime - stall_start) / 1ns) :
        "no stall"), UVM_LOW)
      if (old_sts === FdiStateActive) begin
        left_active = $realtime;
        last_words  = in_stall ? stall_start : $realtime;
      end
      moves++;
      last_move = $realtime;
      moved_at.push_back(last_move);
      old_sts   = state_sts;
    end
  end

  final
    $display("[fdi_move] %s", $sformatf(
      "%m moved %0d times, longest stall %0.1f ns%s", moves,
      longest_stall / 1ns, in_stall ? ", one never ended" : ""));
endinterface
