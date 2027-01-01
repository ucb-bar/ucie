// Checks that both clock Lanes and Track arrive
class remote_repairclk_state extends remote_exchange_state;
  // Clock, its complement and Track. The bit above them is for a spare Lane
  // that the package doesn't have
  localparam bit [2:0] ALL_DETECTED = 3'b111;
  localparam int unsigned SPARE_BIT = 3;

  `uvm_object_utils(remote_repairclk_state)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void enter();
    transmitter.drive(0, 0, 1, 1);
  endfunction

  protected virtual task run_requester();
    sideband_packet results;
    request_plainly(SidebandMsgMbInitRepairClkInitReq);
    transmitter.send_pattern(
        pattern_settings::continuous(PatternKindClockRepair));
    request(SidebandMsgMbInitRepairClkResultReq, results);
    if (results.message_info[2:0] != ALL_DETECTED)
      abandon_handshake("the design doesn't detect a clock Lane or Track");
    request_plainly(SidebandMsgMbInitRepairClkDoneReq);
  endtask

  protected virtual task run_responder();
    sideband_packet packet;
    bit [2:0] detected;
    bit [15:0] info;
    messages.await({SidebandMsgMbInitRepairClkInitReq}, packet);
    receiver.start_detecting();
    answer(packet);
    messages.await({SidebandMsgMbInitRepairClkResultReq}, packet);
    detected = receiver.stop_detecting();
    info = 16'(detected);
    info[SPARE_BIT] = choices.reports_extra_clock;
    answer(packet, info);
    if (detected != ALL_DETECTED)
      abandon_handshake("a clock Lane or Track of the design is missing");
    await_and_answer(SidebandMsgMbInitRepairClkDoneReq);
  endtask

  protected virtual function training_state_e next_state();
    return StateMbInitRepairVal;
  endfunction
endclass
