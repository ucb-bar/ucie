// Remote doesn't respond to a request, or delays its response with Stalls.
// A request that is open for too long must move RDI to LinkError, and a Stall
// must restart its time. The PHY may also drop the link while it waits
class rdi_silent_remote_test extends rdi_held_answer_test;
  localparam int unsigned STALLS_MOST = 3;

  // Weight of the cases that end before the time limit
  protected int unsigned other_ends = 2;

  `uvm_component_utils(rdi_silent_remote_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual task react(sideband_msg_e request);
    realtime last_heard = $realtime;
    put_off(request, last_heard);
    randcase
      3: expect_failure(request, last_heard);
      other_ends: begin
        wait_within_timeout();
        fail_link();
        if ($urandom_range(1)) stall_linkerror();
      end
      other_ends: wait_within_timeout();
    endcase
    end_silence();
  endtask

  // Block sends this request once its earlier request has ended
  local task stall_linkerror();
    partner.wait_for_request(SidebandMsgLinkMgmtRdiReqLinkError);
    stall(SidebandMsgLinkMgmtRdiReqLinkError);
  endtask

  protected virtual task put_off(sideband_msg_e request,
                                 inout realtime last_heard);

    // After a Stall the end of the time limit no longer shows when it started
    if ($test$plusargs("never_stalls")) return;
    repeat ($urandom_range(STALLS_MOST)) begin
      wait_within_timeout();
      if (env.m_rdi_agent.link.status == StatusLinkError)
        `uvm_error("timeout_early", $sformatf(
            "expected RDI to wait %0t for %s, actual LinkError after %0t",
            handshake_timeout * CLOCK_PERIOD, request.name(),
            $realtime - last_heard))
      stall(request);
      last_heard = $realtime;
    end
  endtask

  // "All timeout values specified are -0% and +50%"
  protected task expect_failure(sideband_msg_e request,
                                realtime last_heard);
    realtime shortest = handshake_timeout * CLOCK_PERIOD;
    realtime longest = 3 * shortest / 2;
    realtime elapsed;
    fork begin
      fork
        env.m_rdi_agent.link.wait_for_status(StatusLinkError);
        #(last_heard + 2 * longest - $realtime);
      join_any
      disable fork;
    end join
    elapsed = $realtime - last_heard;
    if (elapsed < shortest || elapsed > longest)
      `uvm_error("timeout", $sformatf(
          "expected LinkError %0t to %0t after %s, actual %0t in %s",
          shortest, longest, request.name(), elapsed,
          status_name(env.m_rdi_agent.link.status)))
    else env.timeouts.judge_timeout(last_heard);
  endtask

  // Response that arrives after the time limit of the block is dropped and
  // must not move RDI out of LinkError
  protected task end_silence();
    if (env.m_rdi_agent.link.status == StatusLinkError && $urandom_range(1))
      partner.forget_requests();
    else begin
      env.refusals.has_late_answers = 1;
      partner.give_answers();
    end
  endtask
endclass
