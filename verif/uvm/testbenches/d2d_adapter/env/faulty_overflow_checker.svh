// Checker of lost packets with a planted fault. It misses one reaction of the
// design to them
class faulty_overflow_checker extends receiver_overflow_checker;
  local register_fault fault;

  // Value of the log before software cleared the bit
  local overflow_kind_e old_kind;

  `uvm_component_utils(faulty_overflow_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  // Mask can keep the pin low, so not every loss triggers the fault. One that
  // needs a clear at the right time counts its moments itself
  protected virtual function void note_verdict(bit is_masked);
    case (fault.kind)
      RegisterFaultHidesOverflowSignal:  fault.moments += !is_masked;
      RegisterFaultKeepsOldOverflowKind: ;
      default:                           fault.moments++;
    endcase
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (fault.kind != RegisterFaultKeepsLinkAfterOverflow)
      super.note_rdi_change(from, item);
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (fault.kind != RegisterFaultKeepsLinkAfterOverflow) super.note_rdi_event(item);
  endfunction

  virtual function void note_fdi_event(layer_event item);
    if (fault.kind != RegisterFaultHidesOverflowSignal) super.note_fdi_event(item);
  endfunction

  virtual function void write_bus(register_bus_item item);
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    if (fault.kind == RegisterFaultChangesOverflowKind && !item.is_write &&
        model.find(item.address) == model.header_log_2)
      changed.data[OVERFLOW_KIND_LSB +: $bits(overflow_kind_e)] ^= 3'b111;
    if (fault.kind == RegisterFaultKeepsOldOverflowKind && !item.is_write &&
        model.find(item.address) == model.header_log_2) keep_kind(changed);
    super.write_bus(changed);
  endfunction

  local function void keep_kind(register_bus_item changed);
    if (clear_met_overdraft && old_kind != OverflowKindNone &&
        possible_kinds.size() != 0 && !possible_kinds.exists(old_kind) &&
        status_checker.has_overflow(changed.start_time)) begin
      fault.moments++;
      changed.data[OVERFLOW_KIND_LSB +: $bits(overflow_kind_e)] = old_kind;
    end else
      old_kind = overflow_kind_e'(
          changed.data[OVERFLOW_KIND_LSB +: $bits(overflow_kind_e)]);
  endfunction
endclass
