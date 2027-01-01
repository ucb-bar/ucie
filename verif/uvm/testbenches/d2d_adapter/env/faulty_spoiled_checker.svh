// Checker of the packets that have to be dropped, with a planted fault. It
// receives one wrong reaction of the design to them
class faulty_spoiled_checker extends spoiled_packet_checker;
  access_fault_e fault;
  int unsigned moments;

  // Longer than the time that is permitted for remaining data
  localparam int unsigned REPEATS = 3;

  `uvm_component_utils(faulty_spoiled_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault set for this checker")
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    adapter_register_event changed =
        adapter_register_event::type_id::create("changed");
    bit ends_parity = item.past_reports.parity_error &&
                      !item.reports.parity_error;
    bit ends_route = item.past_reports.invalid_route &&
                     !item.reports.invalid_route;
    changed.reports = item.reports;
    if (fault == AccessFaultHidesParityReport && item.reports.parity_error) begin
      changed.reports.parity_error = 0;
      moments++;
    end
    if (fault == AccessFaultHidesLostMessage && item.reports.invalid_route) begin
      changed.reports.invalid_route = 0;
      moments++;
    end
    if (fault == AccessFaultRepeatsParityReport && ends_parity ||
        fault == AccessFaultRepeatsLostMessage && ends_route) begin
      moments++;
      fork
        begin
          #(REPEATS * cfg.clock_period);
          super.note_register_event(changed);
        end
      join_none
    end
    else super.note_register_event(changed);
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (fault inside {AccessFaultKeepsSpoiledLink, AccessFaultKeepsUndefinedLink,
                      AccessFaultKeepsUnknownLink, AccessFaultKeepsLinkOfNobody} &&
        item.kind == LayerEventLinkErrorRaised)
      moments += has_seen_one();
    else super.note_rdi_event(item);
  endfunction

  // Only this checker receives the link error
  virtual function void write_spoiled(sideband_packet packet);
    layer_event unasked = layer_event::type_id::create("unasked");
    super.write_spoiled(packet);
    if (fault != AccessFaultEndsLinkForNothing || packet.has_bad_parity() ||
        !packet.is_unused_message()) return;
    unasked.kind = LayerEventLinkErrorRaised;
    super.note_rdi_event(unasked);
    moments++;
  endfunction
endclass
