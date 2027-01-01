// Messages of the design for RDI that had to wait behind a packet of the local
// Adapter. Such a message starts as soon as the low time after that packet has
// ended
class held_back_watch extends uvm_subscriber #(sideband_packet);
  // "32 UI" of low, plus a tolerance for the crossing into the sideband clock
  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam realtime LEAST_GAP = 32 * SIDEBAND_UI;
  localparam realtime TOLERANCE = 2 * SIDEBAND_UI;

  int unsigned held_back[sideband_msg_e];

  local realtime last_end;
  local bit was_adapters;

  `uvm_component_utils(held_back_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    if (t.direction != SidebandDirectionToRemote) return;
    if (was_adapters && !t.is_clock_pattern && t.source == SidebandLayerPhy &&
        t.start_time - last_end <= LEAST_GAP + TOLERANCE)
      held_back[t.message]++;
    was_adapters = !t.is_clock_pattern && t.source != SidebandLayerPhy;
    last_end = $realtime;
  endfunction

  function int unsigned count(sideband_msg_e request,
                              sideband_msg_e answer);
    return (held_back.exists(request) ? held_back[request] : 0) +
           (held_back.exists(answer) ? held_back[answer] : 0);
  endfunction
endclass
