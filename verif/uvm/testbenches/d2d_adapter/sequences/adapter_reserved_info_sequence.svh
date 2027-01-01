// Only the remote requests LinkReset or Disabled, with its reserved bits set.
// The Adapter still has to answer
class adapter_reserved_info_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;

  // Longer than the longest time that an answer may take
  localparam realtime GRACE = 1us;

  `uvm_object_utils(adapter_reserved_info_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Request without an answer stays open, so no other may follow it
  virtual task body();
    bit is_answered = 1;
    for (int i = 0; i < ROUNDS && is_answered; i++) begin
      settle();
      ask_to_leave(is_answered);
      #QUIET_TIME;
    end
    if (is_answered) settle();
  endtask

  local task ask_to_leave(output bit is_answered);
    sideband_msg_e request = $urandom_range(1) ?
        SidebandMsgLinkMgmtAdapter0ReqLinkReset : SidebandMsgLinkMgmtAdapter0ReqDisable;
    bit has_answer;
    fork begin
      fork
        begin
          ask_remote(request);
          has_answer = 1;
        end
        #(p_sequencer.remote_sequencer.cfg.response_limit + GRACE);
      join_any
      disable fork;
    end join
    is_answered = has_answer;
    if (!is_answered)
      `uvm_info("without_answer", request.name(), UVM_LOW)
  endtask
endclass
