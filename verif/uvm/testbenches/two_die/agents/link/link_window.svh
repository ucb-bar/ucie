// Activity of the wires between two training messages
class link_window extends uvm_sequence_item;
  string       label;

  // First word of the message that opened the window, or empty once the step
  // has ended
  string                 step;
  realtime               end_time;
  link_stats_t           stats;
  logic [LINK_LANES-1:0] levels;

  `uvm_object_utils(link_window)

  function new(string name = "");
    super.new(name);
  endfunction

  function real mean_ui();
    return stats.ui_count > 0 ? stats.ui_sum / stats.ui_count : 0.0;
  endfunction

  // Data rate that matches the clock on the wires, in GT/s
  function real rate_gts();
    return mean_ui() > 0.0 ? 1000.0 / mean_ui() : 0.0;
  endfunction

  function real worst_lead(int first, int last_lane);
    real worst = LINK_NO_MARGIN;
    for (int i = first; i <= last_lane; i++)
      if (stats.lead[i] < worst) worst = stats.lead[i];
    return worst;
  endfunction

  function real worst_lag(int first, int last_lane);
    real worst = LINK_NO_MARGIN;
    for (int i = first; i <= last_lane; i++)
      if (stats.lag[i] < worst) worst = stats.lag[i];
    return worst;
  endfunction
endclass
