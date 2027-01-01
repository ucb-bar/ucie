// Runtime Recalibration of the remote, as requester and as responder. It runs
// in parallel with the states, because a flow that a Retrain interrupts still
// has to finish
class remote_recalibration extends remote_activity;
  // Final response to a TX adjust request, after some responses that request
  // more time
  rand tx_adjust_status_e verdict;
  rand int unsigned stalls;

  // Request of the design that waits this long for each response, or forever.
  // A TX adjust request may get some Stalls first
  sideband_msg_e slow_request = SidebandMsgUndefined;
  realtime slow_answer;
  bit leaves_unanswered;

  // Remote sends an undefined response instead of none
  bit answers_undefined;
  int unsigned slow_stalls;

  // Number of received requests, for a test that waits for them
  int unsigned slow_requests_received;
  int unsigned end_requests_received;

  // Number of responses so far that only request more time
  int unsigned stalls_sent;

  // Status of the remote's own TX adjust requests when it left ACTIVE. The
  // remote then has to finish without the response and ignores a later one
  int unsigned repair_requests_made;
  int unsigned finishes_at_once;
  int unsigned finishes_after_waiting;
  int unsigned answers_in_time;

  // Time for which the remote's Receiver samples the design's pattern
  localparam int unsigned LOOK_NS_LEAST = 1000;
  localparam int unsigned LOOK_NS_MOST = 3000;
  localparam int unsigned STALLS_MOST = 3;

  // For a test that has to act when this time ends. 0 selects a random time
  realtime look_time;
  int unsigned looks_begun;

  constraint verdict_is_final_c {
    verdict inside {TxAdjustStatusCompensated, TxAdjustStatusNotCompensated};
    stalls <= STALLS_MOST;
  }

  `uvm_object_utils(remote_recalibration)

  function new(string name = "");
    super.new(name);
  endfunction

  // Design calibrates, and the remote sends the pattern for it
  task serve();
    sideband_packet packet;
    forever begin
      messages.await({SidebandMsgRecalTrackPatternInitReq, SidebandMsgRecalTrackTxAdjustReq,
                      SidebandMsgRecalTrackPatternDoneReq}, packet);
      if (packet.message == SidebandMsgRecalTrackPatternDoneReq) end_requests_received++;
      if (packet.message == slow_request) begin
        slow_requests_received++;
        if (leaves_unanswered) begin
          if (answers_undefined)
            messages.send_undefined(sideband_message_table::get().response_to(
                packet.message));
          continue;
        end
      end
      case (packet.message)
        SidebandMsgRecalTrackPatternInitReq: begin
          delay_response(packet);
          answer(packet);
          if (status.state != StateActive) continue;
          transmitter.run_clock_free(1);
          transmitter.send_track(1);
        end
        SidebandMsgRecalTrackTxAdjustReq: adjust(packet);
        default: begin
          stop_pattern();
          delay_response(packet);
          answer(packet);
        end
      endcase
    end
  endtask

  local task delay_response(sideband_packet packet);
    if (packet.message == slow_request) #(slow_answer);
  endtask

  // Clock continues if the design requested a free-running one
  function void stop_pattern();
    if (!transmitter.is_sending_track()) return;
    transmitter.send_track(0);
    transmitter.run_clock_free(
        status.state == StateActive &&
        status.remote_parameters.requests_running_clock);
  endfunction

  // No further response once the design requested the end
  local task adjust(sideband_packet packet);
    if (!this.randomize()) `uvm_fatal("randomize_failed", "answer to an adjustment")
    if (packet.message == slow_request) stalls = slow_stalls;
    repeat (stalls) begin
      delay_response(packet);
      stalls_sent++;
      answer(packet, 16'(TxAdjustStatusStall));
      if (messages.has_waiting(SidebandMsgRecalTrackPatternDoneReq)) return;
    end
    delay_response(packet);
    answer(packet, 16'(verdict));
  endtask

  // Remote calibrates with the design's pattern and sends TX adjust
  // requests if both sides support them
  task calibrate(int unsigned adjustments);
    request_plainly(SidebandMsgRecalTrackPatternInitReq);
    look_at_pattern();
    if (status.has_runtime_adjustment())
      repeat (adjustments) begin
        if (status.state != StateActive) break;
        request_adjustment();
        look_at_pattern();
      end
    request_plainly(SidebandMsgRecalTrackPatternDoneReq);

    // Response that arrives after the end of the flow has no effect
    while (messages.take({SidebandMsgRecalTrackTxAdjustResp}) != null);
  endtask

  // Samples the pattern for this time, or until the link leaves ACTIVE
  local task look_at_pattern();
    realtime wanted = look_time > 0 ? look_time :
                      $urandom_range(LOOK_NS_MOST, LOOK_NS_LEAST) * 1ns;
    looks_begun++;
    fork
      begin
        fork
          #(wanted);
          wait (status.state != StateActive);
        join_any
        disable fork;
      end
    join
  endtask

  // Once the "LTSM transitions away from Active state then, the Rx must finish
  // the Runtime Recalibration flow"
  local task request_adjustment();
    realtime wait_limit = choices.draw_wait_limit();
    bit is_answered;
    repair_requests_made++;
    fork
      begin
        fork
          begin
            await_adjustment();
            is_answered = 1;
          end
          begin
            wait (status.state == StatePhyRetrain);
            #(wait_limit);
          end
        join_any
        disable fork;
      end
    join
    if (is_answered) answers_in_time += status.state != StateActive;
    else if (wait_limit == 0) finishes_at_once++;
    else finishes_after_waiting++;
  endtask

  local task await_adjustment();
    sideband_packet response;
    request(SidebandMsgRecalTrackTxAdjustReq, response,
            16'($urandom_range(ADJUSTMENT_MOST)));
    while (response.message_info == 16'(TxAdjustStatusStall))
      messages.await({SidebandMsgRecalTrackTxAdjustResp}, response);
  endtask
endclass
