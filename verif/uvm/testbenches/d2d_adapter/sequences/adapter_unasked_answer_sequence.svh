// Remote sends a completion with the tag of the next mailbox request before
// that request has left. The real answer follows it. Other packets may delay it
// in the Adapter, or the completion is a real answer that is just in time
class adapter_unasked_answer_sequence extends adapter_base_sequence;
  typedef enum int {MomentEarly, MomentEarlyBehindOthers, MomentAtOnce} moment_e;

  localparam int unsigned ACCESSES = 60;

  // From the trigger. The request takes a few clocks to leave, and the last of
  // them are its beats
  localparam int unsigned HEAD_START_MOST = 16;

  // Register requests of the remote, as many as its credits allow at once
  localparam int unsigned OTHERS_MOST = 4;
  localparam int unsigned NEVER_ANSWERS = 100;

  // Aimed right after the request, a case that the usual answers rarely reach
  localparam int unsigned AIMED_ANSWERS = 10;

  // Set by the test
  realtime clock_period;

  // Time from the trigger to the start of the answer, so that it is the first
  // packet after the request. The error is measured in the earlier rounds
  localparam realtime FIRST_LEAD = 8ns;
  local realtime lead = FIRST_LEAD;
  local realtime request_left_at;
  local realtime answer_began_at;

  local bit [4:0] next_tag;
  local event request_left;

  `uvm_object_utils(adapter_unasked_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (shows_scenes) situation_log::expect_one("answer_right_behind_request");
    settle();
    fork begin
      fork
        follow_tags();
        begin
          repeat (ACCESSES) begin
            wait (layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status));
            use_mailbox();
          end
          repeat (AIMED_ANSWERS) play_round("answer_right_behind_request");
          finish_scene("answer_right_behind_request");
        end
      join_any
      disable fork;
    end join
    settle();
  endtask

  // The remote answers as well, so an answer that is too early does no harm
  protected virtual task play_round(string scene);
    mailbox_access access = mailbox_access::type_id::create("access");
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    settle();
    start_item(access, -1, p_sequencer.mailbox_sequencer);
    if (!access.randomize() with {flaw == MailboxFlawNone; gap == 0;})
      `uvm_fatal("randomize", "mailbox access")
    carrier.packet = make_answer(access, next_tag);
    answer_began_at = 0;
    request_left_at = 0;
    fork
      finish_item(access);
      begin
        #(lead + $urandom_range(2) * clock_period);
        carrier.start(p_sequencer.rdi_sequencer, this);
      end
    join
    if (answer_began_at == 0 || request_left_at == 0) return;
    lead += request_left_at - answer_began_at;
    if (lead < 0) lead = 0;
  endtask

  // Adapter increments the tags, one for each request
  local task follow_tags();
    mailbox #(sideband_packet) heard = p_sequencer.remote_sequencer.listen();
    sideband_packet packet;
    forever begin
      heard.get(packet);
      if (packet.direction == SidebandDirectionFromRemote && is_completion(packet.opcode) &&
          answer_began_at == 0) answer_began_at = packet.start_time;
      if (packet.direction != SidebandDirectionToRemote || !is_register_request(packet.opcode))
        continue;
      request_left_at = $realtime;
      next_tag = packet.tag + 1;
      ->request_left;
    end
  endtask

  local task use_mailbox();
    moment_e moment;
    int unsigned usual_silence = p_sequencer.remote_sequencer.cfg.silent_percent;
    mailbox_access access = mailbox_access::type_id::create("access");
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    start_item(access, -1, p_sequencer.mailbox_sequencer);
    if (!access.randomize() with {flaw == MailboxFlawNone; gap == 0;})
      `uvm_fatal("randomize", "mailbox access")
    if (!std::randomize(moment)) `uvm_fatal("randomize", "moment")
    carrier.packet = make_answer(access, next_tag);

    // No other sequence answers it then
    if (moment == MomentAtOnce)
      p_sequencer.remote_sequencer.cfg.silent_percent = NEVER_ANSWERS;
    fork
      begin
        if (moment == MomentEarlyBehindOthers)
          #($urandom_range(HEAD_START_MOST) * 1ns);
        finish_item(access);
      end
      begin
        case (moment)
          MomentEarly:   #($urandom_range(HEAD_START_MOST) * 1ns);

          // Tag of the first request isn't known before it has left
          MomentAtOnce: begin
            wait_for_request();
            carrier.packet = make_answer(access, next_tag - 1);
            carrier.packet.credit_return = 1;
          end
          default: #0;
        endcase
        carrier.start(p_sequencer.rdi_sequencer, this);
      end
      if (moment == MomentEarlyBehindOthers) send_others();
    join
    p_sequencer.remote_sequencer.cfg.silent_percent = usual_silence;
  endtask

  // Link may end first, for another reason
  local task wait_for_request();
    fork begin
      fork
        @request_left;
        wait (!layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status));
      join_any
      disable fork;
    end join
  endtask

  // All at the same time, so that they queue up in front of the completion
  local task send_others();
    int unsigned count = $urandom_range(OTHERS_MOST, 1);
    repeat (count)
      fork
        send_other();
      join_none
    wait fork;
  endtask

  local task send_other();
    sideband_register_sequence other =
        sideband_register_sequence::type_id::create("other");
    if (!other.randomize() with {accesses == 1;})
      `uvm_fatal("randomize", "register access")
    other.only_reads = 1;
    other.start(p_sequencer.remote_sequencer, this);
  endtask

  // It fits the request except for its time
  local function sideband_packet make_answer(mailbox_access access,
                                             bit [4:0] tag);
    sideband_packet request = sideband_packet::type_id::create("request");
    sideband_packet answer = sideband_packet::type_id::create("answer");
    request.location = SidebandLocationRdi;
    request.opcode = access.opcode;
    request.tag = tag;
    request.address = access.address_sent();
    request.byte_enable = access.byte_enable_sent();

    // Refusal returns the header, which has the parity of the data
    if (!is_register_read(access.opcode)) request.data = access.data;
    if (!is_64_bit_request(access.opcode)) request.data[63:32] = 0;
    request.destination = REMOTE_DESTINATION;
    request.set_route();
    if (!answer.randomize()) `uvm_fatal("randomize", "answer")
    answer.set_completion(request, $urandom_range(3) != 0
                                       ? SidebandStatusSuccessfulCompletion
                                       : SidebandStatusUnsupportedRequest,
                          {$urandom, $urandom});
    answer.credit_return = 0;
    return answer;
  endfunction
endclass
