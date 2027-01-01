// Local Adapter with two behaviors that the spec allows and the shared
// driver doesn't have. It requests Active in Reset without a previous link,
// which starts a training. It also reacts late to a LinkError, "on a LinkError
// to Reset transition, it is permitted for lp_irdy to be asserted for a few
// clocks"
class eager_adapter_driver extends layer_upper_driver #(virtual rdi_if);
  bit requests_before_training;

  // Adapter's request for Active is visible from the next cycle on
  event asks;

  // Time for which `lp_irdy` stays high in Reset if it was high when the link
  // failed
  bit keeps_ready;
  int unsigned ready_clocks;
  int unsigned ready_held_count;
  local int unsigned clocks_left;
  local bit is_keeping;
  local logic [3:0] status_before;

  `uvm_component_utils(eager_adapter_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit may_ask_for_active();
    return requests_before_training || super.may_ask_for_active();
  endfunction

  protected virtual function void step_engines();
    logic [3:0] request_before = next.lp_state_req;
    super.step_engines();
    if (next.lp_state_req == RequestActive && request_before == RequestNop)
      -> asks;
  endfunction

  // Acknowledge of a stall requires `lp_irdy` low
  protected virtual function void step_data_engines();
    logic [3:0] status = now.pl_state_sts;
    bit is_stalled = now.pl_stallreq !== 0 || now.lp_stallack;
    super.step_data_engines();
    if (status == StatusLinkError && status_before != StatusLinkError)
      is_keeping = keeps_ready && now.lp_irdy === 1;
    if (status == StatusReset && status_before == StatusLinkError &&
        is_keeping) begin
      clocks_left = ready_clocks;
      ready_held_count++;
    end
    status_before = status;
    if (is_stalled || !(status inside {StatusLinkError, StatusReset}) ||
        status == StatusReset && clocks_left == 0) is_keeping = 0;
    if (!is_keeping) return;
    if (status == StatusReset) clocks_left--;
    next.lp_irdy = 1;
  endfunction
endclass
