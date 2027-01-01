// The remote answers a request in time, but with an error. The byte enables
// differ, the data doesn't match the request or its status, or a Stall has such
// an error
class adapter_broken_answer_sequence extends adapter_base_sequence;
  typedef enum int {FlawOtherByteEnables, FlawOtherData, FlawOtherHeader,
                FlawStallWithOtherByteEnables} flaw_e;

  localparam int unsigned ROUNDS = 6;
  localparam int unsigned NEVER_ANSWERS = 100;

  // Answer arrives in this part of the timeout, and so does the correct one
  // after a Stall
  localparam int unsigned FIRST_MOST_PERCENT = 60;
  localparam int unsigned SECOND_MOST_PERCENT = 30;

  // Set by the test
  int unsigned timeout_cycles;

  `uvm_object_utils(adapter_broken_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    int unsigned usual_silence = p_sequencer.remote_sequencer.cfg.silent_percent;
    mailbox #(sideband_packet) heard;
    flaw_e flaw;
    situation_log::expect_one("answer_with_other_byte_enables");
    situation_log::expect_one("answer_with_other_data");
    situation_log::expect_one("broken_stall");
    settle();
    heard = p_sequencer.remote_sequencer.listen();
    repeat (ROUNDS) begin
      flaw = flaw.first();
      do begin
        p_sequencer.remote_sequencer.cfg.silent_percent = NEVER_ANSWERS;
        use_mailbox(heard, flaw);

        // Too many consecutive timeouts would end the link
        p_sequencer.remote_sequencer.cfg.silent_percent = 0;
        send_good_access();
        flaw = flaw.next();
      end while (flaw != flaw.first());
    end
    p_sequencer.remote_sequencer.stop_listening(heard);
    p_sequencer.remote_sequencer.cfg.silent_percent = usual_silence;
    settle();
  endtask

  local task use_mailbox(mailbox #(sideband_packet) heard, flaw_e flaw);
    sideband_packet packet;
    while (heard.try_get(packet));
    fork
      send_good_access();
      begin
        do heard.get(packet);
        while (packet.direction != SidebandDirectionToRemote ||
               !is_register_request(packet.opcode));
        wait_part_of_time(FIRST_MOST_PERCENT);
        send_answer(make_broken_answer(packet, flaw));

        // Credit hasn't been returned yet, and half of these requests get
        // their correct answer
        if (flaw == FlawStallWithOtherByteEnables) begin
          wait_part_of_time(SECOND_MOST_PERCENT);
          if ($urandom_range(1))
            send_answer(make_answer(packet, SidebandStatusSuccessfulCompletion));
          else return_credit();
        end
      end
    join
  endtask

  local task wait_part_of_time(int unsigned percent_most);
    wait_clocks($urandom_range(timeout_cycles * percent_most / 100));
  endtask

  local function sideband_packet make_answer(sideband_packet request,
                                             sideband_status_e status);
    make_answer = sideband_packet::type_id::create("answer");
    if (!make_answer.randomize()) `uvm_fatal("randomize", "answer")
    make_answer.set_completion(request, status, {$urandom, $urandom});
    make_answer.credit_return = status != SidebandStatusCompletionStall;
  endfunction

  local function sideband_packet make_broken_answer(sideband_packet request,
                                                    flaw_e flaw);
    case (flaw)
      FlawOtherByteEnables: begin
        sideband_status_e status = pick_status();
        make_broken_answer = make_answer(request, status);
        change_byte_enables(make_broken_answer, request);
      end
      FlawOtherData: begin
        make_broken_answer = make_answer(request, SidebandStatusSuccessfulCompletion);
        change_form(make_broken_answer);
      end

      // Header of a refusal for another request
      FlawOtherHeader: begin
        make_broken_answer = make_answer(
            request, $urandom_range(1)
            ? SidebandStatusUnsupportedRequest : SidebandStatusCompleterAbort);
        make_broken_answer.data ^= 64'h1 << $urandom_range(63);
      end
      default: begin
        make_broken_answer = make_answer(request, SidebandStatusCompletionStall);
        change_byte_enables(make_broken_answer, request);
      end
    endcase
  endfunction

  local function sideband_status_e pick_status();
    randcase
      2: return SidebandStatusSuccessfulCompletion;
      1: return SidebandStatusUnsupportedRequest;
      1: return SidebandStatusCompleterAbort;
    endcase
  endfunction

  // Only changes byte enables that aren't reserved
  local function void change_byte_enables(sideband_packet answer,
                                          sideband_packet request);
    bit [7:0] flips = is_64_bit_request(request.opcode)
                          ? $urandom_range(255, 1) : $urandom_range(15, 1);
    answer.byte_enable ^= flips;
  endfunction

  local function void change_form(sideband_packet answer);
    sideband_opcode_e right = answer.opcode;
    sideband_opcode_e other;
    if (!std::randomize(other) with {
          other inside {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                        SidebandOpcodeCompletionWith64Data};
          other != right;
        }) `uvm_fatal("randomize", "opcode")
    answer.opcode = other;
    answer.data = {$urandom, $urandom};
    if (other == SidebandOpcodeCompletionWithoutData) answer.data = 0;
    if (other == SidebandOpcodeCompletionWith32Data) answer.data[63:32] = 0;
  endfunction

  local task send_answer(sideband_packet answer);
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    carrier.packet = answer;
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask

  local task return_credit();
    layer_packet_sequence carrier =
        layer_packet_sequence::type_id::create("carrier");
    carrier.packet = sideband_packet::type_id::create("credit");
    if (!carrier.packet.randomize()) `uvm_fatal("randomize", "credit")
    carrier.packet.location = SidebandLocationRdi;
    carrier.packet.set_message(SidebandMsgNopCrd, 1);
    carrier.start(p_sequencer.rdi_sequencer, this);
  endtask
endclass
