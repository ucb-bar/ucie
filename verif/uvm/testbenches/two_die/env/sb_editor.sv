// Flips bits of one sideband packet during its transfer. The far die thereby
// receives packets that software can't make the sender produce, such as
// poisoned data
module sb_editor (
  link_if.channel link,
  output logic    flip
);
  import link_agent_pkg::*;

  // Gap between packets is far longer than this, and a bit is shorter
  localparam realtime PARKED = 2500ps;

  int unsigned count;
  logic [SB_PACKET_BITS-1:0] header = '0;

  // Header with data is followed by a second packet that isn't a header
  bit          payload;

  // Header matched, and its data follows
  bit      in_edit;
  realtime last_edge;

  initial flip = 1'b0;

  always @(posedge link.tx_sb_clk) begin
    if ($realtime - last_edge > PARKED) begin
      payload = !payload && header[4:0] inside {sb_packet::OPS_WITH_DATA};
      count   = 0;
    end else if (count < SB_PACKET_BITS - 1) count++;
    last_edge = $realtime;
    if (payload) begin
      flip = in_edit && link.sb_edit.data_flip[count];
      if (in_edit && count == SB_PACKET_BITS - 1) finish();
    end else begin
      flip = link.sb_edits_asked != link.sb_edits_made && is_wanted() &&
             link.sb_edit.flip[count];
      if (count == SB_PACKET_BITS - 1 && is_wanted() &&
          link.sb_edits_asked != link.sb_edits_made) begin
        if (link.sb_edit.data_flip == 0) finish();
        else in_edit = 1;
      end
    end
  end

  always @(negedge link.tx_sb_clk)
    if (!payload) header[count] = link.tx_sb_data;

  function automatic void finish();
    in_edit = 0;
    link.sb_edits_made++;
  endfunction

  // Only bits ahead of the first flip can be compared, as the rest of the
  // header hasn't arrived yet
  function automatic bit is_wanted();
    return ((header ^ link.sb_edit.match) & link.sb_edit.care) == 0;
  endfunction
endmodule
