// Answers the next request of the mailbox with a completion that fits it except
// for its source, which doesn't exist on the other die. Then the good one
// follows, or none at all. The destination of a good one isn't checked, only
// its tag
class forged_answer_sequence extends adapter_base_sequence;
  typedef enum int {EndingValidAnswerFollows, EndingRemoteAnswers, EndingNothingFollows} ending_e;

  rand ending_e ending;

  // Set by the sequence that started the access
  bit access_is_over;

  // Requests that earlier accesses left open, or null
  unanswered_requests old;

  // Has to get an answer, so that not too many consecutive accesses have none
  bit needs_answer;

  int unsigned old_answer_percent = 40;
  localparam int unsigned STALL_PERCENT = 40;
  localparam int unsigned FREE_TAG_PERCENT = 50;
  localparam int unsigned FORGED_MOST = 2;
  localparam int unsigned DELAY_MOST = 16;
  localparam int unsigned NEVER_ANSWERS = 100;
  localparam bit [2:0] OUR_ADAPTER = REMOTE_DESTINATION | SidebandLayerAdapter;

  local mailbox #(sideband_packet) heard;

  `uvm_object_utils(forged_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    int unsigned usual_silence = p_sequencer.remote_sequencer.cfg.silent_percent;
    heard = p_sequencer.remote_sequencer.listen();
    if (ending != EndingRemoteAnswers)
      p_sequencer.remote_sequencer.cfg.silent_percent = NEVER_ANSWERS;
    answer_request();
    wait (access_is_over);
    p_sequencer.remote_sequencer.stop_listening(heard);
    p_sequencer.remote_sequencer.cfg.silent_percent = usual_silence;
  endtask

  // Link may end first, for another reason. A request may also never leave,
  // if its time ends before a credit is returned
  local task answer_request();
    sideband_packet request;

    // Without a free tag the request can't leave
    if (old != null && old.is_full() &&
        (needs_answer || happens(FREE_TAG_PERCENT))) begin
      #($urandom_range(DELAY_MOST) * 1ns);
      answer_old(.is_stall(0));
    end
    fork begin
      fork
        do heard.get(request);
        while (request.direction != SidebandDirectionToRemote ||
               !is_register_request(request.opcode));
        wait (access_is_over ||
              !layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status));
      join_any
      disable fork;
    end join
    if (request == null || !is_register_request(request.opcode)) return;
    if (happens(old_answer_percent)) answer_old(happens(STALL_PERCENT));
    repeat ($urandom_range(FORGED_MOST, 1)) begin
      send_answer(request, pick_nobody(), 0);
      #($urandom_range(DELAY_MOST) * 1ns);
    end
    if (ending == EndingValidAnswerFollows)
      send_answer(request, $urandom_range(1) ? SidebandLayerAdapter : SidebandLayerPhy,
                  1, $urandom_range(1) ? pick_destination() : OUR_ADAPTER);
    if (ending == EndingNothingFollows) begin
      if (old != null) old.requests.push_back(request);
      wait (access_is_over);
      return_credit();
    end
  endtask

  // Remote has served the request, though its answer was lost
  local task return_credit();
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    carrier.packet = sideband_packet::type_id::create("credit");
    if (!carrier.packet.randomize()) `uvm_fatal("randomize", "credit")
    carrier.packet.location = SidebandLocationRdi;
    carrier.packet.set_message(SidebandMsgNopCrd, 1);
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  // While another access is open. The credit has already been returned
  local task answer_old(bit is_stall);
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    sideband_packet answer = sideband_packet::type_id::create("answer");
    if (old == null || old.requests.size() == 0 ||
        !layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status)) return;
    if (!answer.randomize()) `uvm_fatal("randomize", "old answer")
    answer.set_completion(old.pick(.stays(is_stall)),
                          is_stall
                          ? SidebandStatusCompletionStall : SidebandStatusSuccessfulCompletion,
                          {$urandom, $urandom});
    if (is_stall) answer.vary_stall();
    answer.credit_return = 0;
    answer.set_fixed_route(SidebandLayerAdapter, OUR_ADAPTER);
    carrier.packet = answer;
    `uvm_info("old_answer", $sformatf("%s, %0d left", answer.convert2string(),
                                      old.requests.size()), UVM_LOW)
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  // Only the good answer returns the credit
  local task send_answer(sideband_packet request, bit [2:0] source,
                         bit has_credit, bit [2:0] destination = OUR_ADAPTER);
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    sideband_packet answer = sideband_packet::type_id::create("answer");
    if (!answer.randomize()) `uvm_fatal("randomize", "answer")
    answer.set_completion(request, $urandom_range(3) != 0
                                       ? SidebandStatusSuccessfulCompletion
                                       : SidebandStatusUnsupportedRequest,
                          {$urandom, $urandom});
    answer.credit_return = has_credit;
    answer.set_fixed_route(source, destination);
    carrier.packet = answer;
    `uvm_info("answers", $sformatf("from 0b%0b to 0b%0b %s", source, destination,
                                   answer.convert2string()), UVM_LOW)
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  // With the reserved bits set, an answer to this die is treated as one of our
  // own PHY, and then any source would be valid
  local function bit [2:0] pick_destination();
    pick_destination = $urandom();
    if (p_sequencer.rdi_sequencer.cfg.sends_reserved_bits) pick_destination[2] = 1;
  endfunction

  local function bit [2:0] pick_nobody();
    do pick_nobody = $urandom();
    while (pick_nobody inside {SidebandLayerAdapter, SidebandLayerPhy});
  endfunction
endclass
