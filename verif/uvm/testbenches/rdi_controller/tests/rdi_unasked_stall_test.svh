// While a request of the block is open, the remote repeatedly sends a Stall for
// another request that isn't open. This doesn't affect the open request, so its
// time must continue
class rdi_unasked_stall_test extends rdi_silent_remote_test;
  // This is an error of the remote, which its own monitor reports
  local expected_error_catcher remote_fault;

  // Last Stall arrives late in the time of the request, so a block that
  // counted it for its own request would end far too late
  localparam int unsigned STALLS = 2;
  localparam int unsigned GAP_LEAST_PERCENT = 34;
  localparam int unsigned GAP_MOST_PERCENT = 42;

  // Simulates a block that counts every Stall for its own request
  localparam string TAKES_ANY_STALL = "error=takes_any_stall";
  local bit is_faulty;

  localparam string REMOTE_FAULT = "sideband_link_response_has_request";

  `uvm_component_utils(rdi_unasked_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    is_faulty = $test$plusargs(TAKES_ANY_STALL) && !$test$plusargs("no_fault");

    // Only the end of the time limit shows this fault
    if ($test$plusargs(TAKES_ANY_STALL)) other_ends = 0;
    remote_fault = expected_error_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = REMOTE_FAULT;
    uvm_report_cb::add(null, remote_fault);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.refusals.has_unasked_stalls = 1;
  endfunction

  protected virtual task put_off(sideband_msg_e request,
                                 inout realtime last_heard);
    sideband_msg_e others[$] = {
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqL1,
        SidebandMsgLinkMgmtRdiReqRetrain,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable};
    others = others.find(other) with (answer_to(other) != answer_to(request));
    repeat (STALLS) begin
      #($urandom_range(handshake_timeout * GAP_MOST_PERCENT / 100,
                       handshake_timeout * GAP_LEAST_PERCENT / 100) *
        CLOCK_PERIOD);
      stall(is_faulty ? request : others[$urandom_range(others.size() - 1)]);
    end
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!is_faulty && !remote_fault.caught.is_on())
      `uvm_error("not_caught", {"expected ", REMOTE_FAULT, ", actual none"})
  endfunction
endclass
