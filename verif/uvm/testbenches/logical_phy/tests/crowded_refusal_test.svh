// Messages of two recalibrations, one of each die, wait in parallel with
// the refusal of a power state, and the register accesses of both dies keep the
// sideband busy. If all of them preceded the response, it would be late, so the
// design has to delay some of them. Most rounds of busy_refusal_test have fewer
// of them
class crowded_refusal_test extends busy_refusal_test;
  localparam int unsigned CROWDED_ROUNDS = 40;

  `uvm_component_utils(crowded_refusal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    has_single_requests = 0;
  endfunction

  protected virtual task refuse_once();
    for (int unsigned i = 0; i < CROWDED_ROUNDS; i++)
      refuse_beside_accesses(SleepReqBeforeResp, i % 2 == 1);
  endtask

  protected virtual function bit joins_retrain();
    return 0;
  endfunction

  protected virtual function bit joins_local_handshake();
    return 1;
  endfunction
endclass
