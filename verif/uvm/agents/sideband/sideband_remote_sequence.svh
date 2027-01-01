// Models the remote. Responds to every request of the design until stopped.
// fill_response() and answer_access() may be overridden to change the content.
class sideband_remote_sequence extends sideband_base_sequence;
  sideband_rdi_partner rdi;

  // May be set to give the remote an Adapter with a state. Without one the
  // remote accepts every request of the design's Adapter.
  sideband_adapter_partner adapter;

  // Cleared if a separate model of that layer responds
  bit answers_registers = 1;
  bit answers_training = 1;

  // For a remote that refuses PM requests in Retrain, which needs no waiting
  // time
  bit refuses_at_once;
  bit answers_adapter = 1;
  bit answers_rdi = 1;

  localparam bit [2:0] RETRAIN_TO_TXSELFCAL = 3'b001;
  localparam bit [2:0] RETRAIN_TO_SPEEDIDLE = 3'b010;
  localparam bit [2:0] RETRAIN_TO_REPAIR = 3'b100;
  localparam bit [15:0] VALID_AND_LANES_PASS = 16'h0030;
  localparam bit [15:0] CLOCKS_AND_TRACK_PASS = 16'h0007;
  localparam bit [15:0] VALID_LANE_PASS = 16'h0001;
  localparam bit [15:0] DRIFT_COMPENSATED = 16'h0001;
  localparam bit [15:0] DRIFT_NOT_COMPENSATED = 16'h0002;
  localparam bit [63:0] CLOCK_MODE_AND_PHASE = 64'h0600;

  // Values that the remote sends in the parameter exchange
  bit [3:0] maximum_rate = 4'h5;
  bit [15:0] working_lanes = 16'hFFFF;
  bit [2:0] retrain_encoding = RETRAIN_TO_TXSELFCAL;

  // Remote's registers, indexed by word address
  local bit [31:0] registers[bit [22:0]];
  local semaphore send_lock;

  `uvm_object_utils(sideband_remote_sequence)

  function new(string name = "");
    super.new(name);
    rdi = sideband_rdi_partner::type_id::create("rdi");
    send_lock = new(1);
  endfunction

  virtual task body();
    rdi.link_loss_ends_requests = p_sequencer.cfg.link_loss_ends_requests;
    fork
      answer_packets();
      send_planned_messages(rdi);
      if (adapter != null) send_planned_messages(adapter);
    join
  endtask

  local task answer_packets();
    sideband_packet packet;
    forever begin
      heard.get(packet);
      if (packet.is_clock_pattern) continue;
      if (answers_rdi) rdi.observe(packet);
      if (adapter != null) adapter.observe(packet);
      if (packet.direction == SidebandDirectionToRemote) answer(packet);
    end
  endtask

  // Responses may overtake each other, as each one has its own delay
  local function void answer(sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    if (is_register_request(packet.opcode) && answers_registers)
      fork answer_access(packet); join_none
    else if (messages.is_training_request(packet.message) && answers_training ||
             is_for_plain_adapter(packet))
      fork answer_message(packet); join_none
  endfunction

  // Whether this sequence sends the response, and not the Adapter model
  local function bit is_for_plain_adapter(sideband_packet packet);
    if (packet.message == SidebandMsgParityFeatureReq) return answers_adapter;
    return answers_adapter && adapter == null &&
           packet.message inside {
               SidebandMsgLinkMgmtAdapter0ReqActive, SidebandMsgLinkMgmtAdapter0ReqL1,
               SidebandMsgLinkMgmtAdapter0ReqL2, SidebandMsgLinkMgmtAdapter0ReqLinkReset,
               SidebandMsgLinkMgmtAdapter0ReqDisable};
  endfunction

  local task send_planned_messages(sideband_state_partner partner);
    sideband_state_partner::planned_message_s next;
    forever begin
      partner.planned.get(next);
      fork
        automatic sideband_state_partner::planned_message_s message = next;
        send_planned(partner, message);
      join_none
    end
  endtask

  local task send_planned(sideband_state_partner partner,
                          sideband_state_partner::planned_message_s next);
    sideband_message_table messages = sideband_message_table::get();
    if (next.message inside {SidebandMsgLinkMgmtRdiRspPmnak,
                             SidebandMsgLinkMgmtAdapter0RspPmnak})
      wait_to_refuse();
    else wait_for_delay(p_sequencer.cfg.response_delay);
    if (messages.is_link_management_request(next.message))
      p_sequencer.reserve_link_request(next.message);

    // Link may have been lost during the wait, or the last packet may have
    // been the same message
    send_lock.get(1);
    uvm_wait_for_nba_region();
    if (!partner.is_stale(next)) begin
      partner.note_start(next.message);
      send_packet(make_message(next.message, next.message_info, next.data));
      partner.note_departure(next.message);
    end else if (messages.is_link_management_request(next.message))
      p_sequencer.release_link_request(next.message);
    send_lock.put(1);
  endtask

  // Sends a request of the remote's PHY from Active. If the remote accepts
  // another request first, this one is no longer needed.
  task ask_from_active(sideband_msg_e message);
    p_sequencer.reserve_link_request(message);
    send_lock.get(1);
    uvm_wait_for_nba_region();
    if (rdi.is_in_active()) send_packet(make_message(message));
    else p_sequencer.release_link_request(message);
    send_lock.put(1);
  endtask

  // Retrain may start during the wait, and the refusal is then due
  // immediately
  local task wait_to_refuse();
    fork begin
      fork
        wait_for_delay(p_sequencer.cfg.pm_response_delay);
        wait (refuses_at_once);
      join_any
      disable fork;
    end join
  endtask

  protected task wait_for_delay(random_delay delay);
    #(delay.draw() * p_sequencer.cfg.delay_unit);
  endtask

  protected task send_alone(sideband_packet packet);
    send_lock.get(1);
    send_packet(packet);
    send_lock.put(1);
  endtask

  // Link may go down while a packet waits to be sent
  local task send_on_link(sideband_packet packet, int unsigned session);
    send_lock.get(1);
    if (p_sequencer.link_session == session) send_packet(packet);
    send_lock.put(1);
  endtask

  protected virtual task answer_message(sideband_packet request);
    sideband_packet response;
    sideband_msg_e message =
        sideband_message_table::get().response_to(request.message);
    random_delay delay = p_sequencer.cfg.response_delay;
    int unsigned session = p_sequencer.link_session;
    if (request.message inside {SidebandMsgLinkMgmtAdapter0ReqL1,
                                SidebandMsgLinkMgmtAdapter0ReqL2}) begin
      message = SidebandMsgLinkMgmtAdapter0RspPmnak;
      delay = p_sequencer.cfg.pm_response_delay;
    end

    // Raw Format has no parity feature
    if (request.message == SidebandMsgParityFeatureReq) message = SidebandMsgParityFeatureNak;
    wait_for_delay(delay);
    if (sideband_message_table::get().describe(message).may_stall &&
        happens(p_sequencer.cfg.stall_percent)) begin
      if (p_sequencer.link_session != session) return;
      send_alone(make_message(message, MESSAGE_STALL));
      wait_for_delay(delay);
    end

    // Link of the request may have ended by now
    if (p_sequencer.link_session != session) return;
    response = make_message(message);
    fill_response(request, response);
    send_alone(response);
  endtask

  // By default the remote passes every test and accepts the design's settings
  protected virtual function void fill_response(sideband_packet request,
                                                sideband_packet response);
    case (response.message)
      SidebandMsgTxInitDToCResultsResp, SidebandMsgRxInitDToCResultsResp: begin
        response.message_info = VALID_AND_LANES_PASS;
        response.data = working_lanes;
      end
      SidebandMsgMbInitReversalMbResultResp: response.data = working_lanes;
      SidebandMsgMbInitParamConfigurationResp: begin
        response.data = request.data & CLOCK_MODE_AND_PHASE;
        response.data[3:0] = request.data[3:0] < maximum_rate ?
                             request.data[3:0] : maximum_rate;
      end
      SidebandMsgMbInitRepairClkResultResp:
        response.message_info = CLOCKS_AND_TRACK_PASS;
      SidebandMsgMbInitRepairValResultResp: response.message_info = VALID_LANE_PASS;
      SidebandMsgPhyRetrainRetrainStartResp:
        response.message_info = resolve_retrain(request.message_info[2:0]);
      SidebandMsgRecalTrackTxAdjustResp:
        response.message_info = $urandom_range(1) ? DRIFT_COMPENSATED
                                                  : DRIFT_NOT_COMPENSATED;
      default: ;
    endcase
  endfunction

  // Speed degrade has priority over repair, and repair over a retrain without
  // changes
  local function bit [2:0] resolve_retrain(bit [2:0] requested);
    if (RETRAIN_TO_SPEEDIDLE inside {requested, retrain_encoding})
      return RETRAIN_TO_SPEEDIDLE;
    if (RETRAIN_TO_REPAIR inside {requested, retrain_encoding})
      return RETRAIN_TO_REPAIR;
    return RETRAIN_TO_TXSELFCAL;
  endfunction

  protected virtual task answer_access(sideband_packet request);
    sideband_status_e status = SidebandStatusSuccessfulCompletion;
    sideband_config cfg = p_sequencer.cfg;
    int unsigned session = p_sequencer.link_session;
    random_delay delay = cfg.access_delay.maximum == 0 ? cfg.response_delay
                                                       : cfg.access_delay;
    int unsigned stalls;
    if (happens(cfg.silent_percent)) return;
    wait_for_delay(delay);
    stalls = cfg.access_stalls.maximum == 0 ? happens(cfg.stall_percent)
                                            : cfg.access_stalls.draw();
    repeat (stalls) begin
      if (p_sequencer.link_session != session) return;
      send_completion(request, SidebandStatusCompletionStall);
      wait_for_delay(cfg.stall_gap.maximum == 0 ? delay : cfg.stall_gap);
    end
    if (stalls != 0 && happens(cfg.silent_after_stall_percent)) return;

    // New link must not receive completions for the accesses of the previous
    // one
    if (p_sequencer.link_session != session) return;

    // Poisoned request, one with an undefined value and one for a reserved
    // register block have to be refused
    if (request.poison || request.is_broken_request() ||
        !is_known_block(request))
      status = SidebandStatusUnsupportedRequest;
    else if (happens(cfg.refusal_percent))
      status = $urandom_range(1) ? SidebandStatusUnsupportedRequest : SidebandStatusCompleterAbort;
    if (status == SidebandStatusSuccessfulCompletion && !is_register_read(request.opcode))
      write_registers(request);
    send_completion(request, status);
  endtask

  local function bit is_known_block(sideband_packet request);
    if (is_configuration_access(request.opcode))
      return request.address[23:20] inside {4'h0, 4'hF};
    return request.address[23:20] inside {[4'h0:4'h3], 4'hF};
  endfunction

  // Final completion returns the credit, or a later message does. After a
  // new link initialization all credits are available again.
  local task send_completion(sideband_packet request, sideband_status_e status);
    sideband_packet completion = sideband_packet::type_id::create("completion");
    sideband_config cfg = p_sequencer.cfg;
    int unsigned session = p_sequencer.link_session;
    bit gives_credit = status != SidebandStatusCompletionStall && cfg.has_link_credits;
    if (!completion.randomize()) `uvm_fatal("randomize", "completion")
    completion.set_completion(request, status, read_registers(request));
    if (status == SidebandStatusCompletionStall) completion.vary_stall();
    completion.poison = status == SidebandStatusSuccessfulCompletion &&
                        happens(cfg.poison_percent);
    if (completion.poison) spoil_data(completion);
    completion.credit_return = gives_credit && !cfg.withholds_credits &&
                               $urandom_range(1);
    send_on_link(completion, session);
    if (!gives_credit || completion.credit_return) return;
    if (cfg.request_returns_credit && p_sequencer.link_session == session)
      p_sequencer.owe_credit();
    wait (!cfg.withholds_credits);
    if (cfg.request_returns_credit) begin
      wait_for_delay(cfg.response_delay);
      if (p_sequencer.link_session != session || !p_sequencer.take_owed_credit())
        return;
    end
    send_on_link(make_message(SidebandMsgNopCrd, 1), session);
  endtask

  // Data with the poison bit may have any value and must not be used
  local function void spoil_data(sideband_packet completion);
    if (!carries_data(completion.opcode)) return;
    completion.data = {$urandom, $urandom};
    if (carries_32_bit_data(completion.opcode)) completion.data[63:32] = 0;
  endfunction

  local function bit [22:0] word_index(sideband_packet request, bit is_upper);
    return {is_configuration_access(request.opcode),
            request.address[23:3], request.address[2] | is_upper};
  endfunction

  local function void write_registers(sideband_packet request);
    bit [63:0] merged = read_registers(request);
    foreach (request.byte_enable[i])
      if (request.byte_enable[i])
        merged[BITS_PER_BYTE*i+:BITS_PER_BYTE] =
            request.data[BITS_PER_BYTE*i+:BITS_PER_BYTE];
    registers[word_index(request, 0)] = merged[31:0];
    if (is_64_bit_request(request.opcode))
      registers[word_index(request, 1)] = merged[63:32];
  endfunction

  local function bit [63:0] read_registers(sideband_packet request);
    bit [63:0] value;
    if (registers.exists(word_index(request, 0)))
      value[31:0] = registers[word_index(request, 0)];
    if (is_64_bit_request(request.opcode) &&
        registers.exists(word_index(request, 1)))
      value[63:32] = registers[word_index(request, 1)];
    return value;
  endfunction
endclass
