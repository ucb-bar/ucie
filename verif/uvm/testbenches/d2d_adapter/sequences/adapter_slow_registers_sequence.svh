// Protocol Layer and often the remote have register requests in flight, and
// the registers don't answer. Messages of the remote may not wait behind them
class adapter_slow_registers_sequence extends adapter_base_sequence;
  typedef enum int {RequestPowerManagement, RequestParityFeature, RequestRetrains, RequestLeaves,
                RequestProtocolLeaves} request_e;

  localparam int unsigned ROUNDS = 10;
  localparam int unsigned REQUESTS_LEAST = 2;
  localparam int unsigned REQUESTS_MOST = 40;
  localparam int unsigned CLOCKS_BETWEEN = 800;

  // Set by the test. The limit is far longer than an answer may take
  register_target_driver registers;
  realtime hold_most;

  `uvm_object_utils(adapter_slow_registers_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    request_e each = each.first();
    do begin
      situation_log::expect_one({each.name(), "_UNDER_HELD_REGISTERS"});
      each = each.next();
    end while (each != each.first());
    settle();
    repeat (ROUNDS) begin
      request_e request;
      if (!std::randomize(request)) `uvm_fatal("randomize", "request")
      ask_under_hold(request);
    end
    do begin
      finish_scene({each.name(), "_UNDER_HELD_REGISTERS"});
      each = each.next();
    end while (each != each.first());
    settle();
  endtask

  protected virtual task play_round(string scene);
    request_e request = request.first();
    while ({request.name(), "_UNDER_HELD_REGISTERS"} != scene &&
           request != request.last()) request = request.next();
    ask_under_hold(request);
  endtask

  local task ask_under_hold(request_e request);
    bit was_held;
    state_status_e reached;
    request_state(RequestActive, reached);
    `uvm_info("request", request.name(), UVM_HIGH)
    hold_registers();
    fork
      // Adapter may refuse the first few without the registers
      do use_registers(p_sequencer.software_sequencer);
      while (!was_held);
      begin
        wait (registers.is_holding);
        if ($urandom_range(1)) use_registers(p_sequencer.remote_sequencer);
      end
      begin
        wait (registers.is_holding);
        was_held = 1;

        // Time for the remote to use all of its credits
        #($urandom_range(CLOCKS_BETWEEN) * 1ns);
        ask_in_time(request);
        if (registers.is_holding)
          situation_log::note({request.name(), "_UNDER_HELD_REGISTERS"});
        registers.holds_answers = 0;
        registers.holds_requests = 0;
      end
    join
  endtask

  local function void hold_registers();
    if ($urandom_range(1)) registers.holds_answers = 1;
    else registers.holds_requests = 1;
  endfunction

  local task use_registers(sideband_sequencer side);
    sideband_register_sequence traffic =
        sideband_register_sequence::type_id::create("traffic");
    if (!traffic.randomize() with {
          disable soft accesses;
          accesses inside {[REQUESTS_LEAST:REQUESTS_MOST]};
        }) `uvm_fatal("randomize", "register accesses")
    traffic.only_near_offsets = 1;
    traffic.only_first_block = 1;
    traffic.start(side, this);
  endtask

  // Checkers report a late answer. The registers continue in any case
  local task ask_in_time(request_e request);
    fork begin
      fork
        ask(request);
        #hold_most;
      join_any
      disable fork;
    end join
  endtask

  local task ask(request_e request);
    state_status_e reached;
    case (request)
      RequestPowerManagement:  send_question($urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqL1
                                                   : SidebandMsgLinkMgmtAdapter0ReqL2);
      RequestParityFeature: send_question(SidebandMsgParityFeatureReq);
      RequestRetrains: begin
        command_phy(StatusRetrain);
        p_sequencer.rdi_sequencer.link.wait_for_status(StatusRetrain);
        p_sequencer.fdi_sequencer.link.wait_for_status(StatusRetrain);
        request_state(RequestActive, reached);
      end
      RequestProtocolLeaves: begin
        request_state(RequestLinkReset, reached);
        wait (is_link_down(p_sequencer.fdi_sequencer.link.status));
        request_state(RequestActive, reached);
      end
      default: begin
        void'(p_sequencer.partner.request_exit(
            sideband_adapter_partner::ExitToLinkReset));
        wait (is_link_down(p_sequencer.fdi_sequencer.link.status));
        request_state(RequestActive, reached);
      end
    endcase
  endtask

  local task send_question(sideband_msg_e message);
    sideband_message_sequence question =
        sideband_message_sequence::type_id::create("question");
    question.message = message;
    question.start(p_sequencer.remote_sequencer, this);
  endtask
endclass
