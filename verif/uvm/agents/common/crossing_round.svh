// Models whether the data clock domain may still act on a control clock level
// that has already changed. The level crosses to the data clock, its
// acknowledge crosses back, and only then may the change cross. The model
// counts clock edges, so a stopped clock extends the window.
class crossing_round extends uvm_object;
  // Three synchronizer flops and one edge of uncertainty
  int unsigned edges = 4;

  // For each crossing, the flop that sends the level and the number of edges
  // until the level is visible on the other side
  typedef struct {
    bit forward_level_q;
    bit return_level_q;
    bit change_level_q;
    int unsigned forward_edges_remaining;
    int unsigned return_edges_remaining;
    int unsigned change_edges_remaining;
  } flops_s;

  // Edges of both clocks may fall in the same time step, in either order. Both
  // have to use the flop values from before that time step.
  local flops_s flops_q;
  local flops_s flops;
  local realtime last_edge_time;
  local bit is_open_late;

  `uvm_object_utils(crossing_round)

  function new(string name = "");
    super.new(name);
  endfunction

  function void clear();
    flops = '{default: 0};
    flops_q = flops;
    is_open_late = 0;
  endfunction

  function void note_control_edge(bit level);
    update_window(level);
    flops.forward_level_q = level;
    flops.change_level_q = is_return_level_visible(level);
    flops.return_edges_remaining = is_return_level_sent(level) ?
        edges : count_down(flops_q.return_edges_remaining);
    if (is_forward_level_sent(level)) flops.forward_edges_remaining = edges;
    if (is_change_sent(level)) flops.change_edges_remaining = edges;
  endfunction

  function void note_transmit_edge(bit level);
    update_window(level);
    flops.return_level_q = is_forward_level_visible(level);
    flops.forward_edges_remaining = is_forward_level_sent(level) ? edges
                                           : count_down(flops_q.forward_edges_remaining);
    flops.change_edges_remaining = is_change_sent(level) ? edges
                                           : count_down(flops_q.change_edges_remaining);
    if (is_return_level_sent(level)) flops.return_edges_remaining = edges;
  endfunction

  function bit is_lately();
    return is_open_late;
  endfunction

  local function void update_window(bit level);
    if ($realtime != last_edge_time) flops_q = flops;
    last_edge_time = $realtime;
    is_open_late = is_change_sent(level) || flops_q.change_edges_remaining != 0;
  endfunction

  local function bit is_forward_level_sent(bit level);
    return level || flops_q.forward_level_q;
  endfunction

  local function bit is_forward_level_visible(bit level);
    return is_forward_level_sent(level) || flops_q.forward_edges_remaining != 0;
  endfunction

  local function bit is_return_level_sent(bit level);
    return is_forward_level_visible(level) || flops_q.return_level_q;
  endfunction

  local function bit is_return_level_visible(bit level);
    return is_return_level_sent(level) || flops_q.return_edges_remaining != 0;
  endfunction

  local function bit is_change_sent(bit level);
    return is_return_level_visible(level) || flops_q.change_level_q;
  endfunction

  local function int unsigned count_down(int unsigned edges_remaining);
    return edges_remaining == 0 ? 0 : edges_remaining - 1;
  endfunction
endclass
