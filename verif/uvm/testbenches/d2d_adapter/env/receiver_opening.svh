// Measures how long FDI's receiver has been open, directly at the pins. A
// monitor reports its events with the control clock, and the data clock may be
// faster
class receiver_opening extends uvm_object;
  // Edges this close together count as one, as the periods are rounded
  localparam realtime SAME_EDGE = 0.05ns;

  virtual fdi_if fdi_vif;

  local bit is_open;
  local realtime opened_at;
  local int unsigned edges;

  // Adapter samples the pins at its next control clock. An edge of the data
  // clock that coincides with it still belongs to the time before
  local bit was_seen;
  local realtime seen_at;
  local int unsigned edges_owed;

  // Only needed by a test that aims at an edge
  local realtime last_edge = -1s;
  local realtime last_control_edge = -1s;
  local realtime data_period;
  local realtime control_period;

  // Control clocks for which the answer of the Protocol Layer has been due
  local int unsigned clocks_asked;

  `uvm_object_utils(receiver_opening)

  function new(string name = "");
    super.new(name);
  endfunction

  function int unsigned edges_open();
    return is_open ? edges : 0;
  endfunction

  // Up to and including the first control clock edge after the pins have opened
  function bit is_settling();
    return is_open && (!was_seen || $realtime <= seen_at);
  endfunction

  // Edges of the data clock after that control clock edge
  function int unsigned edges_settled();
    return is_open ? edges_owed : 0;
  endfunction

  // Next edge of the data clock is the first one with an open receiver, if
  // the answer takes `answer_clocks` control clocks. The pins change right
  // after the last of these clocks, and a data clock edge that coincides with
  // it still samples a closed receiver
  function bit is_about_to_open(int unsigned answer_clocks);
    int clocks_left = int'(answer_clocks) + 1 - int'(clocks_asked);
    if (clocks_asked == 0) return 0;
    return last_edge + data_period - last_control_edge >
           clocks_left * control_period + SAME_EDGE;
  endfunction

  // Assumes that the clocks keep their present periods
  function bit is_next_edge_settled();
    if (!is_open) return 0;
    if (was_seen) return 1;
    return last_edge + data_period > last_control_edge + control_period;
  endfunction

  task run();
    fork
      forever begin
        bit was_open = is_open;
        is_open = fdi_vif.pl_rx_active_req === 1 && fdi_vif.lp_rx_active_sts === 1;
        if (is_open && !was_open) begin
          opened_at = $realtime;
          was_seen = 0;
          edges = 0;
          edges_owed = 0;
        end
        @(fdi_vif.pl_rx_active_req, fdi_vif.lp_rx_active_sts);
      end

      // Pins change right after an edge, which still sampled the old values
      forever begin
        @(posedge fdi_vif.data_up_clock);
        data_period = $realtime - last_edge;
        last_edge = $realtime;
        if (is_open && $realtime > opened_at) begin
          edges++;
          if (!is_settling()) edges_owed++;
        end
      end
      forever begin
        @(posedge fdi_vif.clock);
        control_period = $realtime - last_control_edge;
        last_control_edge = $realtime;
        if (is_open && !was_seen && $realtime > opened_at) begin
          was_seen = 1;
          seen_at = $realtime;
        end
        if (fdi_vif.pl_rx_active_req === 1 && fdi_vif.lp_rx_active_sts === 0)
          clocks_asked++;
        else clocks_asked = 0;
      end
    join
  endtask
endclass
