// One period with the forwarded clock parked, or a clock pulse that was cut
// short
class clk_gap_item extends uvm_sequence_item;
  link_gap_t gap;

  `uvm_object_utils(clk_gap_item)

  function new(string name = "");
    super.new(name);
  endfunction

  function bit is_runt();
    return gap.length < gap.last_ui;
  endfunction

  function int length_ui(real ui_ps);
    return int'(gap.length / 1ps / ui_ps);
  endfunction

  // First clock edge of the burst to its first Valid, negative if Valid leads
  function real lead_ui();
    return gap.lead / gap.last_ui;
  endfunction

  function string convert2string();
    return $sformatf(
      {"parked %b/%b for %0.0f ps at %0.3f ps a UI, after %0d edges and %0d ",
       "groups, clock started %0.2f UI before Valid"}, gap.level_p,
      gap.level_n, gap.length / 1ps, gap.last_ui / 1ps, gap.burst_edges,
      gap.burst_groups, lead_ui());
  endfunction
endclass
