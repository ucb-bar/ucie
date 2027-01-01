// Initializes the serial sideband with a pattern, and then with messages
class remote_sbinit_state extends remote_state;
  // Detection requires two patterns of 64 UI. Four more are sent after it,
  // because the other die may have left RESET later
  localparam int unsigned PATTERNS_TO_DETECT = 2;
  localparam int unsigned PATTERNS_AFTER_DETECTION = 4;

  // Pattern is on and off in equal parts of the shortest time limit
  localparam int unsigned PATTERN_PARTS = 8;
  realtime remote_residency_limit;

  // Used by the injected faults
  static bit has_been_deaf;

  `uvm_object_utils(remote_sbinit_state)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task run(output training_state_e next);
    repeat (choices.single_patterns) begin
      messages.send_pattern();
      messages.send(SidebandMsgSbInitOutOfReset);
    end
    send_until_detected();

    // Messages before the pattern belong to the previous link
    messages.forget_messages();
    repeat (PATTERNS_AFTER_DETECTION) messages.send_pattern();
    if (choices.deaf_time != 0) begin
      has_been_deaf = 1;
      #(choices.deaf_time);
      messages.forget_messages();
    end
    do messages.send(SidebandMsgSbInitOutOfReset, choices.sideband_result);
    while (messages.take({SidebandMsgSbInitOutOfReset}) == null ||
           choices.misrouted_message == SidebandMsgSbInitOutOfReset);
    messages.send_early(.is_after_request(0));
    if (choices.done_delay != 0 && messages.has_sent_early)
      #(choices.done_delay);
    if (choices.forgets_early_answers) drop_all(SidebandMsgSbInitDoneResp);
    fork
      request_plainly(SidebandMsgSbInitDoneReq);
      begin
        messages.send_early(.is_after_request(1));
        if (choices.done_answer_delay != 0) #(choices.done_answer_delay);
        await_and_answer(SidebandMsgSbInitDoneReq);
      end
    join

    // Design may have sent more of these messages before it received those
    // of the remote
    drop_all(SidebandMsgSbInitOutOfReset);
    next = StateMbInitParam;
  endtask

  local function void drop_all(sideband_msg_e message);
    while (messages.take({message}) != null);
  endfunction

  local function bit is_detected();
    return messages.patterns_seen >= PATTERNS_TO_DETECT;
  endfunction

  local task send_until_detected();
    realtime part = remote_residency_limit / PATTERN_PARTS;
    while (!is_detected()) begin
      realtime pause_start = $realtime + part;
      while (!is_detected() && $realtime < pause_start)
        messages.send_pattern();
      if (is_detected()) return;
      fork
        begin
          fork
            wait (messages.patterns_seen >= PATTERNS_TO_DETECT);
            #(part);
          join_any
          disable fork;
        end
      join
    end
  endtask
endclass
