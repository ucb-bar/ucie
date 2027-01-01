// Forwards the sideband packets of one die to the other. A test can hold
// packets back, and insert packets that the sender would never send.
module sb_relay (
  link_if.channel link,
  output logic relays,
  output logic sb_clk,
  output logic    sb_data
);
  import uvm_pkg::*;
  import link_agent_pkg::*;
  `include "uvm_macros.svh"

  localparam realtime BIT_TIME = 1250ps;

  // Gap between packets is longer than this many bits
  localparam int      PARKED_BITS = 2;

  sb_raw_t coming;
  int      count;

  // Header with data has arrived, but not its data yet
  bit      half;
  realtime last_edge;
  realtime may_send;
  sb_raw_t held [$];

  // Held packets that later ones may overtake
  sb_raw_t aside [$];
  bit      at_stop = 1'b0;

  initial begin
    relays  = 1'b0;
    sb_clk  = 1'b0;
    sb_data = 1'b0;
    forever begin
      wait (link.sb_relay);
      while (!is_quiet()) #(BIT_TIME);
      relays = 1'b1;

      // Gap is also required after the last packet that was forwarded
      // directly
      may_send = last_edge + (link.sb_gap_bits + 1) * BIT_TIME;
      if ($realtime < may_send) #(may_send - $realtime);
      while (link.sb_relay || held.size() + aside.size() > 0 ||
             !is_quiet()) begin
        if (link.sb_lose) begin
          foreach (aside[i]) link.sb_lost.push_back(aside[i]);
          foreach (held[i])  link.sb_lost.push_back(held[i]);
          held.delete();
          aside.delete();
        end
        if (link.sb_drop && held.size() > 0 && is_dropped(held[0].header)) begin
          link.sb_dropped_last = held.pop_front();
          link.sb_dropped++;
          continue;
        end
        if (!link.sb_stop)
          while (aside.size() > 0) held.push_front(aside.pop_back());
        at_stop = held.size() > 0 && link.sb_stop && is_stop(held[0].header);
        if (at_stop) link.sb_stopped_header = held[0].header;
        if (at_stop && link.sb_let_pass) aside.push_back(held.pop_front());
        link.sb_stopped = at_stop || aside.size() > 0;
        if (link.sb_extra.size() > 0) send(link.sb_extra.pop_front());
        else if (held.size() > 0 && !at_stop) send(held.pop_front());
        else #(BIT_TIME);
      end
      relays = 1'b0;
    end
  end

  always @(posedge link.tx_sb_clk) begin
    if ($realtime - last_edge > PARKED_BITS * BIT_TIME) count = 0;
    last_edge = $realtime;
  end

  always @(negedge link.tx_sb_clk) if (count < SB_PACKET_BITS) begin
    if (half) coming.data[count] = link.tx_sb_data;
    else coming.header[count] = link.tx_sb_data;
    count++;
    if (count == SB_PACKET_BITS) begin
      if (!half) coming.has_data = has_data(coming.header);
      half = !half && coming.has_data;
      if (!half && relays) held.push_back(coming);
      if (!half) begin
        link.tx_header  = coming.header;
        link.tx_packets = link.tx_packets + 1;
      end
    end
  end

  // Die is in reset. A header whose data was cut off must not take the
  // first round of the next training's pattern as its data.
  always @(link.sb_cuts) begin
    if (half)
      `uvm_info("sb_cut_header", $sformatf(
        "a reset took the data of the packet with header 0x%0h, relay %b",
        coming.header, relays), UVM_LOW)
    half  = 1'b0;
    count = 0;
  end

  function automatic bit has_data(logic [SB_PACKET_BITS-1:0] header);
    return header[4:0] inside {sb_packet::OPS_WITH_DATA};
  endfunction

  function automatic bit is_quiet();
    return !half && $realtime - last_edge > PARKED_BITS * BIT_TIME;
  endfunction

  function automatic bit is_stop(logic [SB_PACKET_BITS-1:0] header);
    return ((header ^ link.sb_stop_match) & link.sb_stop_care) == 0;
  endfunction

  function automatic bit is_dropped(logic [SB_PACKET_BITS-1:0] header);
    return ((header ^ link.sb_drop_match) & link.sb_drop_care) == 0;
  endfunction

  task automatic send(sb_raw_t packet);
    send_bits(packet.header);
    if (!packet.has_data) return;
    if (link.sb_splits > 0) begin
      link.sb_in_split = 1;
      #(link.sb_split_time);
      link.sb_in_split = 0;
      if (link.sb_splits > 0) link.sb_splits--;
    end
    send_bits(packet.data);
  endtask

  task automatic send_bits(logic [SB_PACKET_BITS-1:0] bits);
    foreach (bits[i]) begin
      sb_clk  = 1'b1;
      sb_data = bits[SB_PACKET_BITS - 1 - i];
      #(BIT_TIME / 2);
      sb_clk = 1'b0;
      #(BIT_TIME / 2);
    end
    sb_data = 1'b0;
    #(link.sb_gap_bits * BIT_TIME);
  endtask
endmodule
