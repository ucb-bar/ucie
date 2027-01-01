// Checker of the error pins with a planted fault. It receives them with one
// error, as if the design had made it
class faulty_signal_checker extends error_signal_checker;
  local register_fault fault;

  // Time at which FDI left LinkError with the fatal pin high
  local realtime pin_ended_at = -1s;
  local realtime last_error_at = -1s;
  localparam int unsigned CLOCKS_TO_COME_BACK = 8;

  `uvm_component_utils(faulty_signal_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  protected virtual function void note_error_pins(layer_event item);
    layer_event changed;
    bit fatal_rises = item.now.pl_trainerror && !item.past.pl_trainerror;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an event")
    changed.now = item.now;
    changed.past = item.past;
    case (fault.kind)
      RegisterFaultInvertsSeverity: begin
        changed.now.pl_nferror = fatal_rises;
        changed.now.pl_trainerror = item.now.pl_nferror;
        changed.past.pl_trainerror = 0;
      end
      RegisterFaultSignalsTwice: changed.now.pl_cerror |= item.now.pl_nferror | fatal_rises;
      RegisterFaultHidesPhyError: changed.now.pl_nferror = 0;
      RegisterFaultLosesFatalAtExit, RegisterFaultLosesFatalAfterExit,
      RegisterFaultLosesErrorAtExit:
        if (fatal_rises && is_near_exit()) begin
          changed.now.pl_trainerror = 0;
          fault.moments++;
        end
      default: ;
    endcase
    super.note_error_pins(changed);
  endfunction

  // Pin of the earlier error has just fallen, and the new error occurred
  // with that, before it or after it
  local function bit is_near_exit();
    bit came_after = last_error_at > pin_ended_at;
    if ($realtime - pin_ended_at > CLOCKS_TO_COME_BACK * cfg.clock_period)
      return 0;
    if (fault.kind == RegisterFaultLosesErrorAtExit) return last_error_at == pin_ended_at;
    return came_after == (fault.kind == RegisterFaultLosesFatalAfterExit);
  endfunction

  // Adapter loses the error, so it doesn't request LinkError on RDI either
  virtual function void note_rdi_event(layer_event item);
    if (fault.kind == RegisterFaultLosesErrorAtExit && item.kind == LayerEventLinkErrorRaised &&
        is_near_exit()) return;
    super.note_rdi_event(item);
  endfunction

  virtual function void note_error(link_register status, int unsigned index);
    link_register mask = status == model.correctable_status
        ? model.correctable_mask : model.uncorrectable_mask;
    layer_event raised = layer_event::type_id::create("raised");
    super.note_error(status, index);
    last_error_at = $realtime;

    // One round of errors is enough for these
    if (is_mine()) fault.moments++;
    if (raises_fatal_pin(mask, index)) begin
      raised.past = '0;
      raised.now = '0;
      raised.now.pl_trainerror = 1;
      super.note_error_pins(raised);
    end
    if (fault.kind == RegisterFaultIgnoresMask && mask.get_mirrored_value() >> index & 1)
      note_signal(status == model.correctable_status ? ErrorSignalCorrectable
                                                     : ErrorSignalNonfatal);
  endfunction

  // Fatal pin rises for an error that isn't fatal or that is masked
  local function bit raises_fatal_pin(link_register mask, int unsigned index);
    bit is_masked = mask.get_mirrored_value() >> index;
    bit is_fatal = mask != model.correctable_mask &&
                   model.uncorrectable_severity.get_mirrored_value() >> index;
    case (fault.kind)
      RegisterFaultRaisesFatalWithOther:  return !is_masked && !is_fatal;
      RegisterFaultRaisesFatalWhenMasked: return is_masked;
      default:                            return 0;
    endcase
  endfunction

  protected virtual function bit is_fatal_pin_up();
    if (fault.kind != RegisterFaultKeepsFatalSignal) return super.is_fatal_pin_up();
    fault.moments++;
    return 1;
  endfunction

  local function bit is_mine();
    return fault.kind inside {[RegisterFaultInvertsSeverity:RegisterFaultKeepsLinkAfterFatal]};
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (from == StatusLinkError && is_fatal_up) pin_ended_at = $realtime;
    super.note_fdi_change(from, item);
    if (fault.kind == RegisterFaultInventsSignal) note_signal(ErrorSignalCorrectable);
  endfunction

  protected virtual function link_error_request_e link_error_request(
      realtime since);
    return fault.kind == RegisterFaultKeepsLinkAfterFatal
        ? LinkErrorRequestNone : super.link_error_request(since);
  endfunction
endclass
