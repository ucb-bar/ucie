// Remote and the Protocol Layer use registers continuously while other
// sideband traffic uses the same channel. No state change of the link occurs,
// as it would only hide errors
class adapter_remote_access_sequence extends adapter_base_sequence;
  rand int unsigned accesses;
  constraint many_accesses_c { accesses inside {[30:60]}; }

  // Side that requests power management continuously and is refused each
  // time. A die that requests power management may not refuse the other, so at
  // most one of them does
  rand bit protocol_wants_sleep;
  rand bit remote_wants_sleep;
  constraint one_is_awake_c { !(protocol_wants_sleep && remote_wants_sleep); }

  rand bit software_is_busy;

  // Refusal takes far longer than an access, so the accesses continue until
  // this many have occurred
  rand int unsigned refusals;
  constraint some_refusals_c { refusals inside {[5:30]}; }

  localparam int unsigned BROKEN_PERCENT = 20;

  // Off where a write could change the behavior of the design
  bit may_write;

  local bit is_finished;

  `uvm_object_utils(adapter_remote_access_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    `uvm_info("sleep", $sformatf("requested by the Protocol Layer 0b%0b, %s 0b%0b",
                                 protocol_wants_sleep, "by the remote",
                                 remote_wants_sleep), UVM_LOW)
    settle();
    is_finished = 0;
    fork
      keep_busy(p_sequencer.remote_sequencer);
      if (software_is_busy) keep_busy(p_sequencer.software_sequencer);
      begin
        repeat (refusals) begin
          if (protocol_wants_sleep) ask_above();
          if (remote_wants_sleep) ask_from_remote();
        end
        is_finished = 1;
      end
    join
    settle();
  endtask

  local task keep_busy(sideband_sequencer side);
    do access_registers(side);
    while (!is_finished);
  endtask

  local task access_registers(sideband_sequencer side);
    sideband_register_sequence traffic =
        sideband_register_sequence::type_id::create("traffic");
    if (!traffic.randomize() with {accesses == local::accesses;})
      `uvm_fatal("randomize", "register accesses")
    traffic.only_reads = !may_write;
    traffic.broken_percent = BROKEN_PERCENT;
    traffic.only_near_offsets = $urandom_range(1);
    traffic.start(side, this);
  endtask

  // After a refusal the Protocol Layer has to return to Active before it
  // requests power management again
  local task ask_above();
    state_status_e reached;
    request_state($urandom_range(1) ? RequestL1 : RequestL2, reached);
    request_state(RequestActive, reached);
  endtask

  local task ask_from_remote();
    sideband_message_sequence question =
        sideband_message_sequence::type_id::create("question");
    question.message = $urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqL1
                                         : SidebandMsgLinkMgmtAdapter0ReqL2;
    question.start(p_sequencer.remote_sequencer, this);
  endtask
endclass
