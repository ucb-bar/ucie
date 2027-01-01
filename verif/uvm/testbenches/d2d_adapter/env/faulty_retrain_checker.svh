// Checker with a planted fault. A reset of the controller ended a Retrain, and
// the checker receives another Retrain request on the next link
class faulty_retrain_checker extends link_hierarchy_checker;
  local register_fault fault;

  `uvm_component_utils(faulty_retrain_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    layer_event request = layer_event::type_id::create("request");
    super.note_rdi_change(from, item);
    if (fault.kind != RegisterFaultRepeatsRetrain || !retrain_was_cut_off ||
        !is_active(link.rdi) || is_active(from)) return;
    request.kind = LayerEventRequestChanged;
    request.now = item.now;
    request.now.lp_state_req = RequestRetrain;
    fault.moments++;
    note_rdi_event(request);
  endfunction
endclass
