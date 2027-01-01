// Informs the checkers of this testbench when RDI restarts
class rdi_judge_watch extends judge_watch;
  uvm_analysis_imp #(layer_event, rdi_judge_watch) event_imp;
  layer_link_status link;

  `uvm_component_utils(rdi_judge_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
  endfunction

  protected virtual function bit is_link_up();
    return link.status == StatusActive;
  endfunction

  virtual function void write(layer_event item);
    if (item.kind == LayerEventStatusChanged &&
        item.now.pl_state_sts === StatusActive) note_link_up();
    if (item.kind == LayerEventResetEnded ||
        item.kind == LayerEventStatusChanged && is_link_down(item.now.pl_state_sts) &&
        !is_link_down(item.past.pl_state_sts)) note_disturbance();
  endfunction
endclass
