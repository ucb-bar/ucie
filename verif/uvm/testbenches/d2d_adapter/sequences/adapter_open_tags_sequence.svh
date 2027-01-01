// Requests without an answer keep their tag. This sequence uses up all tags,
// and then old requests are answered or stalled while another request is open
// or none
class adapter_open_tags_sequence extends adapter_base_sequence;
  localparam int unsigned TAGS = 32;
  localparam int unsigned UNANSWERED_IN_A_ROW = 7;
  localparam int unsigned ACCESSES_MOST = 90;
  localparam int unsigned ROUNDS = 6;

  // Enough to keep an access open for more than twice its timeout, if each
  // Stall restarted the timeout
  localparam int unsigned OLD_STALLS = 6;
  localparam int unsigned STALL_GAP_PERCENT = 40;

  // Late enough that a timeout that restarted there would end too late
  localparam int unsigned RETRAIN_LEAST_PERCENT = 60;
  localparam int unsigned RETRAIN_MOST_PERCENT = 85;
  localparam int unsigned ANSWERS_AFTER_RETRAIN = 4;
  localparam int unsigned ACCESSES_AT_RESET = 3;
  localparam int unsigned ACCESSES_AFTER = 3;
  localparam int unsigned RESET_MOST = 60;

  // Clocks for an answer in flight to arrive
  localparam int unsigned CLOCKS_BETWEEN = 20;

  // Clocks around the timeout of an access
  localparam int unsigned CLOCKS_AROUND = 4;

  // Around the clocks in which a request leaves
  localparam int unsigned EARLY_CASES = 12;
  localparam int unsigned PAIR_CASES = 12;
  localparam int unsigned HEAD_START_MOST = 16;

  // Clocks before and after the end of an access without a credit
  localparam int unsigned LAST_CLOCKS = 6;

  // Clocks for the PHY to wake up and for both requests to leave
  localparam int unsigned CLOCKS_ASLEEP = 24;

  // Clocks for which software leaves the shortest time in the register
  localparam int unsigned CUT_MOST = 6;

  // Reason why the first of two accesses has ended as its request leaves
  typedef enum int {FirstEndReset, FirstEndNoCredit, FirstEndPhyAsleep,
                FirstEndTimeoutShortened} first_end_e;

  // Remote is at fault and sends completions before it has the request
  bit answers_early;

  // Set by the test
  int unsigned timeout_cycles;
  adapter_register_driver settings;

  local sideband_packet open[bit [4:0]];
  local realtime left_at[bit [4:0]];
  local mailbox #(sideband_packet) heard;
  local int unsigned requests;
  local bit [4:0] last_tag;

  `uvm_object_utils(adapter_open_tags_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    int unsigned usual_silence = p_sequencer.remote_sequencer.cfg.silent_percent;
    settle();

    // Earlier open tags aren't in the list of this sequence, and a new link has
    // none
    take_link_down();
    settle();
    heard = p_sequencer.remote_sequencer.listen();
    fork begin
      fork
        follow_requests();
        follow_link();
        if (answers_early) begin
          answer_before_requests();
          answer_first_of_two();
        end
        else run_cases();
      join_any
      disable fork;
    end join
    p_sequencer.remote_sequencer.stop_listening(heard);
    p_sequencer.remote_sequencer.cfg.silent_percent = usual_silence;
    settle();
  endtask

  local task run_cases();
    use_up_tags();

    // Without a free tag nothing may leave, and a Stall frees none
    use_mailbox();
    access_with_answer(.is_stall(1));
    access_with_answer(.is_stall(0));
    repeat (ROUNDS) answer_beside_open_access($urandom_range(1));
    repeat (2) stall_beside_open_access(.is_retrained(0));
    stall_beside_open_access(.is_retrained(1));

    // Link stays the same one through a Retrain, and so do the tags
    use_up_tags();
    retrain();
    use_mailbox();
    repeat (ANSWERS_AFTER_RETRAIN) access_with_answer(.is_stall(0));
    use_up_tags();
    repeat (ACCESSES_AFTER) access_with_answer(.is_stall(0));
    use_up_tags();
    reset_registers();
    repeat (ACCESSES_AFTER) access_with_answer(.is_stall(0));
    use_up_tags();
    take_link_down();
    settle();
    open.delete();
    repeat (ACCESSES_AFTER) use_mailbox();
  endtask

  // The only free tag is in a completion as its request leaves. That request
  // still has no answer then, so nothing else may leave after it. Often it
  // leaves for lack of a credit as the time of its access ends
  local task answer_before_requests();
    situation_log::expect_one("one_tag_free");
    repeat (EARLY_CASES) begin
      mailbox_access access = make_access();
      mailbox_access next;
      bit [4:0] free_tag = 0;
      bit is_starved = $urandom_range(1);
      if (!$cast(next, access.clone())) `uvm_fatal("clone", "not an access")
      use_up_tags();
      answer_old(0);
      wait_clocks(CLOCKS_BETWEEN);
      if (open.size() != TAGS - 1) continue;
      situation_log::note("one_tag_free");
      while (open.exists(free_tag)) free_tag++;
      answer_none(1);
      if (is_starved) spend_credits();
      fork
        begin
          send_access(access);

          // Starts at once, and nothing of it may leave. It equals the first
          // one, as the first may end before it leaves
          send_access(next);
        end
        begin
          if (is_starved)
            wait_clocks(timeout_cycles - LAST_CLOCKS +
                        $urandom_range(2 * LAST_CLOCKS));
          let_go();
          wait_clocks($urandom_range(is_starved ? LAST_CLOCKS
                                                : HEAD_START_MOST));
          send_answer(make_request(access, free_tag), 0);
        end
      join
      return_credit();

      // Too many consecutive timeouts would end the link
      answer_old(0);
      wait_clocks(CLOCKS_BETWEEN);
      answer_none(0);
      use_mailbox();
    end
  endtask

  // Two tags are free. The access of the first request ends as that one leaves,
  // so that the next request follows directly, and the completion for the first
  // one began too early to free its tag. No third request may leave
  local task answer_first_of_two();
    situation_log::expect_one("two_tags_free");
    repeat (PAIR_CASES) begin
      mailbox_access first = make_long_read();
      mailbox_access second;
      bit [4:0] free_tag = 0;
      first_end_e reason;
      if (!std::randomize(reason) with {
            reason dist {FirstEndTimeoutShortened := 6, [FirstEndReset:FirstEndPhyAsleep] := 1};
          }) `uvm_fatal("randomize", "reason")

      // Equal, so that a completion for one of them fits the other as well
      if (!$cast(second, first.clone())) `uvm_fatal("clone", "not an access")
      use_up_tags();
      repeat (2) begin
        answer_old(0);
        wait_clocks(CLOCKS_BETWEEN);
      end
      if (open.size() != TAGS - 2) continue;
      situation_log::note("two_tags_free");
      while (open.exists(free_tag)) free_tag++;
      answer_none(1);
      `uvm_info("pair", reason.name(), UVM_LOW)
      if (reason == FirstEndNoCredit) spend_credits();
      if (reason == FirstEndPhyAsleep) p_sequencer.rdi_sequencer.cfg.withholds_wake = 1;
      fork
        begin
          send_access(first);
          send_access(second);
          use_mailbox();
        end
        begin
          case (reason)
            FirstEndReset: begin
              wait_clocks($urandom_range(HEAD_START_MOST));
              fork
                reset_shortly();
              join_none
            end
            FirstEndTimeoutShortened: begin
              wait_clocks($urandom_range(HEAD_START_MOST));
              fork
                cut_timeout();
              join_none
            end
            FirstEndNoCredit:
              wait_clocks(timeout_cycles - LAST_CLOCKS +
                          $urandom_range(2 * LAST_CLOCKS));
            default:
              wait_clocks(timeout_cycles + $urandom_range(CLOCKS_ASLEEP));
          endcase
          let_go();
          wait_clocks($urandom_range(LAST_CLOCKS));
          send_answer(make_request(first, free_tag), 0);
        end
      join
      repeat (2) return_credit();

      // Too many consecutive timeouts would end the link
      answer_old(0);
      wait_clocks(CLOCKS_BETWEEN);
      answer_none(0);
      use_mailbox();
    end
  endtask

  local task cut_timeout();
    settings.set_timeout(1);
    wait_clocks($urandom_range(CUT_MOST, 1));
    settings.set_timeout(timeout_cycles);
  endtask

  // Request as it will leave, so that the completion is right except for
  // its time
  local function sideband_packet make_request(mailbox_access access,
                                              bit [4:0] tag);
    sideband_packet request = sideband_packet::type_id::create("request");
    request.location = SidebandLocationRdi;
    request.opcode = access.opcode;
    request.tag = tag;
    request.address = access.address_sent();
    request.byte_enable = access.byte_enable_sent();
    request.destination = REMOTE_DESTINATION;
    request.set_route();
    return request;
  endfunction

  // Answer from time to time resets the count of consecutive timeouts
  local task use_up_tags();
    for (int i = 1; i <= ACCESSES_MOST && open.size() < TAGS; i++) begin
      bit is_answered = i % (UNANSWERED_IN_A_ROW + 1) == 0;
      answer_none(!is_answered);
      use_mailbox();
      if (!is_answered) return_credit();
    end
    `uvm_info("tags", $sformatf("%0d open", open.size()), UVM_LOW)
    answer_none(1);
  endtask

  local function void answer_none(bit is_silent);
    p_sequencer.remote_sequencer.cfg.silent_percent = is_silent ? 100 : 0;
  endfunction

  // Old access ends at any point in the time of the new one, or right after
  // it. The new one gets its answer from the remote's own sequence
  local task access_with_answer(bit is_stall);
    answer_none(0);
    fork
      use_mailbox();
      begin
        wait_clocks($urandom_range(timeout_cycles + CLOCKS_AROUND));
        answer_old(is_stall, .spares_last(1));
      end
    join
  endtask

  local task answer_beside_open_access(bit is_stall);
    int unsigned earlier;
    if (open.size() > TAGS - 2) answer_old(0);
    wait_clocks(CLOCKS_BETWEEN);
    answer_none(1);
    earlier = requests;
    fork
      use_mailbox();
      begin
        sideband_packet request;
        wait (requests != earlier);
        request = open[last_tag];
        wait_clocks($urandom_range(timeout_cycles / 2));
        answer_old(is_stall, .spares_last(1));
        wait_clocks($urandom_range(timeout_cycles / 2));

        // Half of them get their own answer
        if ($urandom_range(1)) send_answer(request, 0);
      end
    join
    return_credit();
  endtask

  // Remote keeps stalling old requests, or the link retrains. Neither
  // restarts the time of the open access, which gets no answer
  local task stall_beside_open_access(bit is_retrained);
    bit is_over;
    if (open.size() > TAGS - 2) answer_old(0);
    wait_clocks(CLOCKS_BETWEEN);
    answer_none(1);
    fork
      begin
        use_mailbox();
        is_over = 1;
      end
      begin
        if (is_retrained) begin
          wait_clocks(timeout_cycles *
                      $urandom_range(RETRAIN_MOST_PERCENT,
                                     RETRAIN_LEAST_PERCENT) / 100);
          command_phy(StatusRetrain);
        end
        for (int i = 0; i < OLD_STALLS && !is_over; i++) begin
          wait_clocks(timeout_cycles * STALL_GAP_PERCENT / 100);
          if (!is_over) answer_old(1, .spares_last(1));
        end
      end
    join
    return_credit();
    settle();
  endtask

  // Link stays up through that as well. Software may start an access again
  // as soon as its registers have left the reset
  local task reset_registers();
    adapter_register_item item = adapter_register_item::type_id::create("item");
    `uvm_info("tags", $sformatf("registers reset with %0d open", open.size()),
              UVM_LOW)
    answer_none(1);
    start_item(item, -1, p_sequencer.register_sequencer);
    item.operation = AdapterRegisterOperationLinkReset;
    item.clocks = $urandom_range(RESET_MOST, 1);
    finish_item(item);
    repeat (ACCESSES_AT_RESET) use_mailbox();
  endtask

  local task reset_shortly();
    adapter_register_item item = adapter_register_item::type_id::create("item");
    start_item(item, -1, p_sequencer.register_sequencer);
    item.operation = AdapterRegisterOperationLinkReset;
    item.clocks = 1;
    finish_item(item);
  endtask

  local task retrain();
    command_phy(StatusRetrain);
    wait (p_sequencer.rdi_sequencer.link.status == StatusRetrain);
    settle();
  endtask

  // Tags of a link that went down don't matter any more, even if nothing is
  // received until the next one is up
  local task follow_link();
    forever begin
      wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
      open.delete();
      wait (!is_link_down(p_sequencer.rdi_sequencer.link.status));
    end
  endtask

  local task follow_requests();
    forever begin
      sideband_packet packet;
      heard.get(packet);
      if (is_link_down(p_sequencer.rdi_sequencer.link.status)) open.delete();
      if (packet.direction == SidebandDirectionToRemote && is_register_request(packet.opcode))
      begin
        if (left_at.exists(last_tag) && open.exists(last_tag))
          `uvm_info("gap", $sformatf("%0.0f ns from request to request",
                                     packet.start_time - left_at[last_tag]),
                    UVM_LOW)
        open[packet.tag] = packet;
        left_at[packet.tag] = $realtime;
        last_tag = packet.tag;
        requests++;
      end
      if (packet.direction != SidebandDirectionToRemote && is_completion(packet.opcode) &&
          !packet.is_stall() && open.exists(packet.tag) &&
          packet.start_time > left_at[packet.tag]) open.delete(packet.tag);
      if (packet.direction != SidebandDirectionToRemote && open.exists(packet.tag) &&
          is_completion(packet.opcode) &&
          packet.start_time <= left_at[packet.tag])
        `uvm_info("too_early", $sformatf(
            "tag %0d, began %0.0f ns before its request was out, %s",
            packet.tag, left_at[packet.tag] - packet.start_time,
            packet.tag == last_tag ? "the last one" : "another one behind it"),
            UVM_LOW)
    end
  endtask

  local task answer_old(bit is_stall, bit spares_last = 0);
    bit [4:0] tags[$];
    foreach (open[tag])
      if (!spares_last || tag != last_tag) tags.push_back(tag);
    if (tags.size() == 0 ||
        !layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status)) return;
    send_answer(open[tags[$urandom_range(tags.size() - 1)]], is_stall);
  endtask

  local task send_answer(sideband_packet request, bit is_stall);
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    sideband_packet answer = sideband_packet::type_id::create("answer");
    if (!answer.randomize()) `uvm_fatal("randomize", "answer")
    answer.set_completion(request, is_stall ? SidebandStatusCompletionStall
                                            : SidebandStatusSuccessfulCompletion,
                          {$urandom, $urandom});
    if (is_stall) answer.vary_stall();

    // Credit has already been returned
    answer.credit_return = 0;
    carrier.packet = answer;
    `uvm_info("old_answer", $sformatf("%s, %0d open", answer.convert2string(),
                                      open.size()), UVM_LOW)
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  // Remote has served the request, though its answer got lost
  local task return_credit();
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    if (!layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status)) return;
    carrier.packet = sideband_packet::type_id::create("credit");
    if (!carrier.packet.randomize()) `uvm_fatal("randomize", "credit")
    carrier.packet.location = SidebandLocationRdi;
    carrier.packet.set_message(SidebandMsgNopCrd, 1);
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  local function mailbox_access make_access();
    make_access = mailbox_access::type_id::create("access");
    if (!make_access.randomize() with {flaw == MailboxFlawNone; gap == 0;})
      `uvm_fatal("randomize", "mailbox access")
  endfunction

  // Its completion is the longest there is
  local function mailbox_access make_long_read();
    make_long_read = mailbox_access::type_id::create("access");
    if (!make_long_read.randomize() with {
          flaw == MailboxFlawNone; gap == 0;
          opcode inside {SidebandOpcodeMemoryRead64, SidebandOpcodeConfigurationRead64};})
      `uvm_fatal("randomize", "mailbox access")
  endfunction

  local task use_mailbox();
    send_access(make_access());
  endtask

  local task send_access(mailbox_access access);
    start_item(access, -1, p_sequencer.mailbox_sequencer);
    finish_item(access);
    `uvm_info("tags", $sformatf("%s, %0d open", access.result_text(),
                                open.size()), UVM_HIGH)
  endtask
endclass
