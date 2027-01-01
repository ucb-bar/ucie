// Error test in which the remote requests LinkError directly behind its own
// request. This breaks only the rule "the source of these messages must only
// have one outstanding request at a time". The block must still follow it, also
// while it waits before a PM refusal
class rdi_hasty_linkerror_test extends rdi_overtaken_request_test;
  // After the latest time for a second response
  localparam realtime REFUSAL_TIME = 2 * PM_RESPONSE_LIMIT;

  `uvm_component_utils(rdi_hasty_linkerror_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rounds = 18;
    remote_patience = MESSAGE_TIME;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    // Disables the check of that one rule for LinkError. No stall in this test
    // is long, so the limit for the block's responses applies again
    remote_cfg.request_timeout = 0;
    remote_cfg.response_limit = HANDSHAKE_TIMEOUT * CLOCK_PERIOD;
  endfunction

  protected virtual function void list_requests(
      ref sideband_msg_e requests[$]);
    super.list_requests(requests);
    requests.push_back(SidebandMsgLinkMgmtRdiReqL1);
    requests.push_back(SidebandMsgLinkMgmtRdiReqL2);
  endfunction

  // PM request that LinkError overtook gets no response on this link, and the
  // new request gets its own
  protected virtual task check_next_link();
    int unsigned refusals_before;
    use_short_stalls();
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    refusals_before = env.outcomes.refusals_sent;
    send_request(SidebandMsgLinkMgmtRdiReqL1);
    #REFUSAL_TIME;
    env.outcomes.judge_new_refusal(env.outcomes.refusals_sent -
                                   refusals_before);
  endtask
endclass
