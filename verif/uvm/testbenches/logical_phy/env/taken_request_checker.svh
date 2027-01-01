// Design has to accept each link management request of the remote, also
// where no response is required. An unconsumed request is reported as a
// sideband fault, although the remote behaved correctly
class taken_request_checker extends uvm_subscriber #(sideband_packet);
  local virtual control_if control_vif;

  // Much more than the delay of a packet from its last bit to its consumer, and
  // less than the duration of the next packet on the wire
  localparam realtime TIME_TO_TAKE = 100ns;

  local string last_message;
  local realtime last_received;
  int unsigned requests_judged;

  route_checker routes;
  early_request_watch early;
  adapter_edge_watch adapter_edges;

  // Pin is sticky after the first fault. After that only the event of a
  // further fault is conclusive, if `broken_message_checker` finds no other
  // reason for it
  local int unsigned requests_after_fault;
  local realtime event_at = -1s;

  `uvm_component_utils(taken_request_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(posedge control_vif.has_unread_message);
        `uvm_info("sideband_fault", $sformatf(
            "after %s, which came at %0t", last_message, last_received), UVM_LOW)
      end
      forever begin
        @(control_vif.cb);
        if (control_vif.cb.has_fatal_packet !== 1) continue;

        // `adapter_edges` processes the same edge first
        uvm_wait_for_nba_region();
        if (!adapter_edges.explains_report()) event_at = $realtime;
      end
    join
  endtask

  virtual function void write(sideband_packet t);
    if (!t.is_clock_pattern && t.direction == SidebandDirectionFromRemote) begin
      last_message = t.message.name();
      last_received = $realtime;
    end
    if (t.direction == SidebandDirectionToRemote || !counts_for_design(t) ||
        !sideband_message_table::get().is_link_management_request(t.message))
      return;
    if (early.is_early(t)) return;
    requests_after_fault += control_vif.has_unread_message !== 0;
    fork
      judge(t.message, control_vif.has_unread_message !== 0);
    join_none
  endfunction

  local task judge(sideband_msg_e message, bit had_fault);
    realtime came_at = $realtime;
    int unsigned invalid_routes_from_adapter = routes.invalid_routes_from_adapter;
    #(TIME_TO_TAKE);
    judging_log::note(get_name());
    requests_judged++;
    if (had_fault ? event_at >= came_at &&
                    routes.invalid_routes_from_adapter == invalid_routes_from_adapter :
                    control_vif.has_unread_message !== 0)
      `uvm_error("req_is_accepted", $sformatf(
          "expected %s to be taken, actual a sideband fault", message.name()))
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("accepted_reqs", $sformatf(
        "%0d requests checked, %0d arrived after an earlier fault",
        requests_judged, requests_after_fault), UVM_LOW)
  endfunction
endclass
