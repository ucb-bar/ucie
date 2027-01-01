// Measures in the model of the design's PHY how close Valid changes to the
// clock edges that sample it. The limits are those of the model, so a phase
// counts as sampled on an edge only where the model decides at random. Bound
// into the model of a receiving Lane, and only the instance of Valid reports.
`timescale 1ps/1fs
module valid_edge_watch #(
  parameter real SETUP_PS = 0.0,
  parameter real HOLD_PS  = 0.0,

  // Delay from the clock edge to the comparator's output
  parameter real DECIDED_PS = 0.0
) (
  input logic clk,
  input logic valid
);
  import uvm_pkg::*;

  bit      is_valid_lane;
  realtime last_change = -1.0e9;
  realtime last_sample = -1.0e9;

  initial is_valid_lane = uvm_is_match("*.rxvalid.*", $sformatf("%m"));

  always @(clk) if (is_valid_lane && !$isunknown(clk)) begin
    last_sample = $realtime;
    u_first_ui.note_change(0, (last_sample - last_change) / 1ps, SETUP_PS,
                           HOLD_PS);
    if (u_first_ui.spoil_ps > 0.0) fork
      spoil(clk, last_sample - last_change);
    join_none
  end

  always @(valid) if (is_valid_lane) begin
    last_change = $realtime;
    u_first_ui.note_change(1, (last_change - last_sample) / 1ps, SETUP_PS,
                           HOLD_PS);
  end

  // Only for an injected fault. Inverts a decision that the model made well
  // outside of its limits, but closer to a change of Valid than `spoil_ps`.
  task automatic spoil(bit rising, realtime since_change);
    realtime sampled  = $realtime;
    real     distance = since_change / 1ps;
    bit      outside  = distance >= SETUP_PS;
    #((DECIDED_PS + 1.0) * 1ps);
    if (last_change >= sampled) begin
      real behind = (last_change - sampled) / 1ps;
      if (behind <= HOLD_PS) outside = 0;
      if (behind < distance) distance = behind;
    end
    if (!outside || distance >= u_first_ui.spoil_ps) return;
    if (rising) RX_EDIT_DCC.odd = ~RX_EDIT_DCC.odd;
    else RX_EDIT_DCC.even = ~RX_EDIT_DCC.even;
    u_first_ui.spoiled++;
  endtask
endmodule

bind RX_EDIT_DCC valid_edge_watch #(
  .SETUP_PS   (T_SETUP),
  .HOLD_PS    (T_HOLD),
  .DECIDED_PS (T_HOLD + T_DEC)
) u_valid_edge_watch (
  .clk   (clk),
  .valid (din)
);
