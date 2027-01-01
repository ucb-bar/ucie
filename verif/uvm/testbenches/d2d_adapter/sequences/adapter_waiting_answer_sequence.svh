// Protocol Layer raises lp_linkerror while FDI is stalled for a request for
// Disabled. The answer is given as the stall ends. If the completion of a read
// has occupied the bus by then, the answer leaves behind it, with RDI down
class adapter_waiting_answer_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 120;

  // Clocks that FDI takes to answer a stall
  localparam int unsigned STALL_ANSWER_LEAST = 4;
  localparam int unsigned STALL_ANSWER_MOST = 6;

  // From the stall to the answer of the registers. The Adapter's own answer
  // follows that of FDI after some clocks, later with separate clocks, and has
  // to find the bus busy
  localparam int unsigned REGISTER_ANSWER_MOST = 12;

  // From the answer of FDI to lp_linkerror, in addition to the time of the
  // completion. The link has to end just before the bus is free, as a packet
  // that waits longer is lost
  localparam int unsigned ERROR_DELAY_MOST = 4;

  // Header and the data of a completion, and a message without data
  localparam int unsigned COMPLETION_BITS = 128;
  localparam int unsigned MESSAGE_BITS = 64;

  // Clocks and the registers of a seed may prevent these events from
  // meeting. So the rounds that have to reach the scene use the measured times.
  // An answer counts as late from the third clock after the end of the link.
  // The completion begins up to three clocks ahead of the answer
  localparam int unsigned MEASURED_ROUNDS = 6;
  localparam int unsigned CLOCKS_UNTIL_LATE = 2;
  localparam int unsigned LEAD_MOST = 3;
  local int answer_times[$];
  local int stall_times[$];
  local int completion_times[$];
  local int error_times[$];

  // For everything in flight as the link is up again
  localparam int unsigned REST_CLOCKS = 200;

  // Adapter may have nothing left to stall
  localparam int unsigned STALL_MOST = 400;

  // With a slow clock of the PHY, where the scene may not be possible
  localparam int unsigned AIMED_ROUNDS = 60;

  // Set by the test
  register_target_driver registers;

  `uvm_object_utils(adapter_waiting_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    registers.delay.set_range(0, 0);
    p_sequencer.rdi_sequencer.cfg.gap_delay.set_range(0, 0);
    p_sequencer.rdi_sequencer.cfg.transition_delay.set_range(0, 0);
    p_sequencer.fdi_sequencer.cfg.raises_error_at_once = 1;
    p_sequencer.fdi_sequencer.cfg.acknowledge_delay.set_range(STALL_ANSWER_LEAST,
                                                         STALL_ANSWER_MOST);
    settle();
    repeat (ROUNDS) play_round("");
    if (situation_log::times("answer_waited_for_bus") == 0)
      repeat (MEASURED_ROUNDS) measure();
    finish_scene("answer_waited_for_bus");
    if (!shows_scenes)
      repeat (AIMED_ROUNDS) play_round("answer_waited_for_bus");
    settle();
  endtask

  protected virtual task play_round(string scene);
    bit is_measured = scene != "" && answer_times.size() != 0;
    bit is_after_answer = 0;
    int register_wait = $urandom_range(REGISTER_ANSWER_MOST);
    int error_wait = $urandom_range(ERROR_DELAY_MOST + completion_clocks());
    if (is_measured)
      choose_waits(is_after_answer, register_wait, error_wait);
    registers.holds_answers = 1;
    fork
      begin
        read_register();
        ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
      end
    join_none
    wait_for_stall();
    fork
      begin
        if (is_after_answer) wait_for_stall_answer();
        wait_clocks(register_wait);
        registers.holds_answers = 0;
      end
    join_none
    wait_for_stall_answer();
    wait_clocks(error_wait);
    raise_link_error();
    bring_up();
    wait fork;
  endtask

  // Completion occupies the bus shortly before the answer is due, and the
  // link ends early enough for the answer to be late behind it. Both waits
  // count from the answer of FDI to the stall. If the registers have to answer
  // before that, the first one counts from the stall
  local function void choose_waits(output bit is_after_answer,
                                   output int register_wait,
                                   output int error_wait);
    int completion_at = pick(answer_times) - $urandom_range(LEAD_MOST);
    int link_ends_at = completion_at +
        $urandom_range(completion_clocks() - CLOCKS_UNTIL_LATE);
    register_wait = completion_at - pick(completion_times);
    is_after_answer = register_wait >= 0;
    if (!is_after_answer)
      register_wait = no_less_than_none(pick(stall_times) + register_wait);
    error_wait = no_less_than_none(link_ends_at - pick(error_times));
  endfunction

  local function int pick(const ref int times[$]);
    return times[$urandom_range(times.size() - 1)];
  endfunction

  local function int no_less_than_none(int clocks);
    return clocks > 0 ? clocks : 0;
  endfunction

  local function int clocks_since(realtime start, realtime now = $realtime);
    return $rtoi((now - start) / clock_period);
  endfunction

  local task measure();
    measure_answer();
    measure_completion();
    measure_error();
  endtask

  // From the stall to the answer of FDI, and from there to that of the Adapter
  local task measure_answer();
    realtime stalled_at, stall_answered_at;
    listen_anew();
    fork
      ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
    join_none
    wait_for_stall();
    stalled_at = $realtime;
    wait_for_stall_answer();
    stall_answered_at = $realtime;
    p_sequencer.fdi_sequencer.link.wait_for_status(StatusDisabled);
    wait_clocks(REST_CLOCKS);
    note_start(stall_answered_at, answer_times);
    if (answer_times.size() > stall_times.size())
      stall_times.push_back(clocks_since(stalled_at, stall_answered_at));
    bring_up();
    wait fork;
  endtask

  // From the answer of the registers to the completion on the bus
  local task measure_completion();
    realtime answered_at;
    registers.holds_answers = 1;
    read_register();
    wait_clocks(REST_CLOCKS);
    listen_anew();
    answered_at = $realtime;
    registers.holds_answers = 0;
    wait_clocks(REST_CLOCKS);
    note_start(answered_at, completion_times);
  endtask

  // From lp_linkerror to RDI in LinkError
  local task measure_error();
    realtime raised_at = $realtime;
    fork
      raise_link_error();
    join_none
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusLinkError);
    error_times.push_back(clocks_since(raised_at));
    bring_up();
    wait fork;
  endtask

  // Start of the first packet to the remote since then, other than credits
  local function void note_start(realtime since, ref int times[$]);
    sideband_packet packet;
    while (take_heard(packet)) begin
      if (packet.direction != SidebandDirectionToRemote ||
          packet.start_time < since ||
          !(is_completion(packet.opcode) ||
            packet.message == SidebandMsgLinkMgmtAdapter0RspDisable)) continue;
      times.push_back(clocks_since(since, packet.start_time));
      return;
    end
  endfunction

  protected function int unsigned completion_clocks();
    return COMPLETION_BITS / p_sequencer.rdi_sequencer.cfg.config_width;
  endfunction

  protected function int unsigned message_clocks();
    return MESSAGE_BITS / p_sequencer.rdi_sequencer.cfg.config_width;
  endfunction

  // Shorter than settle(), so that there is time for many rounds
  protected task bring_up();
    state_status_e reached;
    do begin
      request_state(RequestActive, reached);
      wait_clocks(REST_CLOCKS);
    end while (p_sequencer.fdi_sequencer.link.status != StatusActive);
  endtask

  local task wait_for_stall();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    repeat (STALL_MOST) begin
      if (fdi.asks_for_stall || fdi.is_leaving) return;
      wait_clocks(1);
    end
  endtask

  local task wait_for_stall_answer();
    repeat (STALL_MOST) begin
      if (p_sequencer.fdi_sequencer.link.is_leaving) return;
      wait_clocks(1);
    end
  endtask

  protected task read_register();
    long_read_sequence access = long_read_sequence::type_id::create("access");
    access.start(p_sequencer.remote_sequencer, this);
  endtask
endclass
