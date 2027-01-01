// Sends completions without a request, some with a parity error, and a few
// register requests. A parity error is sent in every state except Active.PMNAK,
// and the pins confirm the state. No legal Adapter sends either packet, as this
// block makes no requests and only the Protocol Layer sends requests over FDI.
// A completion is accepted with any value of its reserved bits and with a
// credit. A request leads to LinkError, like a parity error.
class protocol_completion_sequence extends protocol_base_sequence;
  rand int unsigned rounds;
  constraint a_few_c { rounds inside {[6:14]}; }

  localparam int unsigned PACKETS_MOST = 4;
  localparam int unsigned DISTANCE_MOST = 60;
  localparam int unsigned BAD_PERCENT = 40;
  localparam int unsigned WORDS_MOST = 6;
  localparam int unsigned REQUEST_PERCENT = 30;
  localparam int unsigned RESERVED_PERCENT = 50;

  // Request returns no credit, and the model has a limited number
  localparam int unsigned REQUESTS_MOST = 3;
  localparam int unsigned TRIES_MOST = 10;

  local int unsigned requests;

  `uvm_object_utils(protocol_completion_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    set_enables('1);
    p_sequencer.permission.obeys_when_absent = 1;
    repeat (rounds) begin
      clear_requests();
      set_request(UserRequestActive, 1);
      wait_for_status(StatusActive);
      fork
        exchange_words($urandom_range(WORDS_MOST, 1),
                       $urandom_range(WORDS_MOST, 1));
      join_none
      if ($urandom_range(1)) take_link_down(pick_state());
      repeat ($urandom_range(PACKETS_MOST, 1)) begin
        if (requests < REQUESTS_MOST && happens(REQUEST_PERCENT))
          send_adapter_request();
        send_completion(happens(BAD_PERCENT));
      end
    end
    send_bad_one_in_each_state();
    p_sequencer.permission.obeys_when_absent = 0;
    settle();
  endtask

  // No other packet follows, so only this one can cause the LinkError. An
  // earlier packet doesn't count, as another LinkError may have hidden its
  // response. If the state ends before the packet arrives, the packet is sent
  // again.
  local task send_bad_one_in_each_state();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    layer_config usual;
    state_status_e states[$] = '{StatusReset, StatusActive, StatusRetrain,
                                 StatusLinkReset, StatusDisabled,
                                 StatusLinkError};
    if (!$cast(usual, adapter.clone())) `uvm_fatal("clone", "adapter")
    adapter.ends_itself_percent = 0;
    adapter.linkreset_ends_itself_percent = 0;
    states.shuffle();
    #(2 * p_sequencer.cfg.patience());
    foreach (states[i]) begin
      int unsigned earlier = count_in(states[i]);
      for (int unsigned k = 0; k < TRIES_MOST; k++)
        if (count_in(states[i]) == earlier) send_bad_one_in(states[i]);
      if (count_in(states[i]) == earlier)
        `uvm_error("scene_missed", $sformatf(
            "expected a bad completion in %s, actual none in %0d tries",
            states[i].name(), TRIES_MOST))
    end
    adapter.copy(usual);
  endtask

  local function int unsigned count_in(state_status_e state);
    return p_sequencer.error_checker.bad_completions_in(state);
  endfunction

  local task send_bad_one_in(state_status_e state);
    clear_requests();
    set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);

    // Block leaves Reset and Retrain without a request of the user
    p_sequencer.permission.set_entry(StatusActive, state == StatusActive);
    if (state == StatusReset) begin
      take_link_down(StatusLinkReset);
      command_adapter(StatusReset);
      wait_for_status(StatusReset);
    end else if (state != StatusActive) take_link_down(state);
    send_completion(1);
    #(2 * p_sequencer.cfg.patience());
    p_sequencer.permission.set_entry(StatusActive, 1);
  endtask

  local function state_status_e pick_state();
    state_status_e states[$] = '{StatusRetrain, StatusLinkReset,
                                 StatusDisabled, StatusLinkError};
    return states[$urandom_range(states.size() - 1)];
  endfunction

  // Link stays down, as the user has no other request. A corrupted packet
  // from the previous round may still lead to LinkError first.
  local task take_link_down(state_status_e target);
    set_request(UserRequestActive, 0);
    command_adapter(target);
    fork
      begin
        fork
          wait_for_status(target);
          wait_for_status(StatusLinkError);
        join_any
        disable fork;
      end
    join
  endtask

  local task send_completion(bit is_bad);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    #($urandom_range(DISTANCE_MOST) * 1ns);
    if (!packet.randomize() with {
          location == SidebandLocationFdi;
          opcode inside {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                         SidebandOpcodeCompletionWith64Data};})
      `uvm_fatal("randomize", "completion")
    packet.set_fixed_route(packet.source, $urandom_range(7));
    if (is_bad)
      packet.error = $urandom_range(1) ? SidebandErrorBadControlParity : SidebandErrorBadDataParity;
    if (happens(RESERVED_PERCENT)) packet.fill_reserved_bits();
    packet.credit_return = $urandom_range(1);
    send(packet);
  endtask

  // Legal packet, so the route is its only error
  local task send_adapter_request();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {
          location == SidebandLocationFdi;
          opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                         SidebandOpcodeDmsRead64,
                         SidebandOpcodeConfigurationRead32, SidebandOpcodeConfigurationWrite64};})
      `uvm_fatal("randomize", "request")
    packet.set_fixed_route(SidebandLayerAdapter, $urandom_range(7));
    requests++;
    `uvm_info("adapter_request", packet.convert2string(), UVM_LOW)
    send(packet);
  endtask

  // Bus accepts the next packet only after this one has been sent
  local task send(sideband_packet packet);
    layer_packet_sequence sending =
        layer_packet_sequence::type_id::create("sending");
    sending.packet = packet;
    sending.start(p_sequencer.fdi_sequencer, this);
  endtask
endclass
