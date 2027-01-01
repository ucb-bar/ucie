// Finds the working Lanes and reduces the width where some Lanes fail. Each
// round is a test and an exchange of codes, until neither die changes its width
class remote_repairmb_state extends remote_exchange_state;
  // One code for each round so far
  local lane_map_e local_codes[$];
  local lane_map_e remote_codes[$];
  local lane_map_e is_queue_full_for_remote[$];
  local bit has_changed[$];

  // Width according to the two codes only
  local link_width_s remote_width;
  local bit is_through_with_tests;

  // Number of rounds whose response was sent, because a round ends with it on
  // this side
  local int unsigned rounds_answered;

  `uvm_object_utils(remote_repairmb_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(1, 1, 1, 1);
    local_codes.delete();
    remote_codes.delete();
    is_queue_full_for_remote.delete();
    has_changed.delete();
    remote_width.transmit = status.full_width();
    remote_width.receive = status.full_width();
    is_through_with_tests = 0;
    rounds_answered = 0;
  endfunction

  protected virtual task run_requester();
    int unsigned round = 0;
    request_plainly(SidebandMsgMbInitRepairMbStartReq);
    do begin
      sideband_packet response;
      lane_map_e code;
      test_lanes(code);
      local_codes.push_back(code);
      settle_round();
      request(SidebandMsgMbInitRepairMbApplyDegradeReq, response,
              16'(choices.code_of(code, status.is_x8())));
      if (code == LaneMapNone) abandon_handshake("no width left on the Transmitter");
      round++;
      wait (has_changed.size() >= round && rounds_answered >= round);
    end while (has_changed[round-1]);
    is_through_with_tests = 1;
    request_plainly(SidebandMsgMbInitRepairMbEndReq);
  endtask

  // Software's bursts are used only if each is long enough for a detection
  local function pattern_settings settings_for_detection();
    pattern_settings settings =
        choices.settings_for_detection(StateMbInitRepairMb);
    if (choices.is_undetectable(StateMbInitRepairMb)) return settings;
    if (settings.kind == PatternKindLaneId &&
        settings.burst_ui < pattern_judge::ITERATIONS_TO_DETECT *
                            training_pattern::LANE_ID_BITS)
      settings = pattern_settings::continuous(PatternKindLaneId);
    return settings;
  endfunction

  local task test_lanes(output lane_map_e code);
    transmit_test_requester test =
        transmit_test_requester::type_id::create("test");
    share_with(test);
    test.settings = settings_for_detection();
    test.run();
    code = map_of_working_lanes(test.passing_lanes, status.transmit_map,
                                status.is_x8());
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    await_and_answer(SidebandMsgMbInitRepairMbStartReq);
    forever begin
      messages.await({SidebandMsgStartTxInitDToCPointTestReq,
                      SidebandMsgMbInitRepairMbApplyDegradeReq,
                      SidebandMsgMbInitRepairMbEndReq}, packet);
      case (packet.message)
        SidebandMsgStartTxInitDToCPointTestReq:
          if (!is_through_with_tests || !choices.is_done_with_tests_at_end)
            serve_test(packet);
        SidebandMsgMbInitRepairMbApplyDegradeReq: take_code(packet);
        default:                                  break;
      endcase
    end
    answer(packet);
  endtask

  local task serve_test(sideband_packet packet);
    transmit_test_responder test =
        transmit_test_responder::type_id::create("test");
    share_with(test);
    test.needs_iterations = 1;
    test.run(packet);
  endtask

  // Response waits until both widths are set, which requires both codes. A
  // design that continues after the last round still gets its response
  local task take_code(sideband_packet packet);
    lane_map_e code = status.read_map(packet.message_info[2:0]);
    if (code == LaneMapNone) begin
      answer(packet);
      abandon_handshake("no width left on the design's Transmitter");
    end
    if (is_through_with_tests) begin
      answer(packet);
      return;
    end
    remote_codes.push_back(code);
    is_queue_full_for_remote.push_back(choices.full_by(packet.message_info[2:0],
                                               status.full_width()));
    settle_round();
    wait (has_changed.size() >= remote_codes.size());
    answer(packet);
    rounds_answered++;
  endtask

  local function void settle_round();
    link_width_s width;
    link_width_s partner;
    int unsigned round = has_changed.size();
    if (local_codes.size() <= round || remote_codes.size() <= round) return;
    width = settle_width(local_codes[round], remote_codes[round],
                         is_queue_full_for_remote[round], choices.narrows_at_once);
    partner = settle_width(remote_codes[round], local_codes[round],
                           status.full_width(), choices.narrows_at_once);
    has_changed.push_back(width.transmit != status.transmit_map ||
                          width.receive != status.receive_map ||
                          partner != remote_width);
    remote_width = partner;
    status.transmit_map = width.transmit;
    status.receive_map = width.receive;
    status.remote_receive_map = partner.receive;
    status.remote_transmit_map = remote_codes[round];
    transmitter.drive(1, 1, 1, 1);
  endfunction

  protected virtual function training_state_e next_state();
    return StateMbTrainValVref;
  endfunction
endclass
