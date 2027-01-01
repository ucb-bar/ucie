// Remote's Adapter requests LinkReset or Disabled as soon as both responses
// to the requests for Active are sent. If RDI follows those responses late, the
// request crosses its transition to Active
class crossed_active_test extends overtaken_request_test;
  localparam int unsigned ROUNDS = 4;

  `uvm_component_utils(crossed_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual task run_races();
    repeat (ROUNDS) begin
      overtake(OvertakenReqActive,
               $urandom_range(1) ? OvertakingEventRemoteLinkReset : OvertakingEventRemoteDisabled);
      bring_up_link();
      exchange_data();
    end
  endtask

  protected virtual function void hold_back(bit is_held);
  endfunction

  protected virtual task await_moment();
    env.remote.rdi.wait_for_active();
  endtask
endclass
