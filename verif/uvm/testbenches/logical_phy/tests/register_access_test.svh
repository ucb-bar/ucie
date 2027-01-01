// Local Adapter requests registers of its PHY. This PHY has none there,
// because the Adapter holds all of them, but RDI allows the request
class local_access_sequence extends sideband_register_sequence;
  // Requests for the registers of a management fabric are "always targeted at
  // the local D2D or PHY registers". This PHY has none
  localparam int unsigned FABRIC_PERCENT = 40;

  `uvm_object_utils(local_access_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = super.make_request(free_tag);
    packet.poison = 0;
    if (!is_configuration_access(packet.opcode) && happens(FABRIC_PERCENT))
      packet.set_dms_opcode();
    packet.set_fixed_route(SidebandLayerAdapter, SidebandLayerPhy);
    return_credit();
    return packet;
  endfunction

  // Sequencer uses one of the remote's credits for each request, which
  // isn't required here
  local function void return_credit();
    sideband_packet returned = sideband_packet::type_id::create("returned");
    returned.opcode = SidebandOpcodeMessageWithoutData;
    returned.message = SidebandMsgNopCrd;
    returned.message_info = 1;
    returned.direction = SidebandDirectionToRemote;
    p_sequencer.write(returned);
  endfunction
endclass

// Both Adapters read and write each other's registers, and the PHY forwards
// their requests and completions. Meanwhile the link carries data, retrains,
// refuses a power state or goes down, so those messages share the sideband with
// the accesses. The local Adapter also sends requests without a link
class register_access_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 6;
  localparam int unsigned ACCESSES_LEAST = 8;
  localparam int unsigned ACCESSES_MOST = 24;
  localparam int unsigned ACCESSES_WITHOUT_LINK = 6;
  localparam int unsigned REFUSALS_PERCENT = 20;
  localparam int unsigned BAD_ROUTE_PERCENT = 15;

  localparam logic [3:0] RESET_CODE = 0;
  localparam realtime REFUSALS_OVER = 1us;

  // Slow Adapter lets packets accumulate in the PHY
  localparam int unsigned SLOW_PERCENT = 50;
  localparam int unsigned SLOW_CLOCKS_MOST = 400;

  // Delay after the start of the accesses, before another event occurs on the
  // link
  localparam int unsigned PAUSE_NS_MOST = 3000;

  // Some seeds also address the local PHY
  localparam int unsigned SEEDS_PER_LOCAL = 4;
  localparam int unsigned LOCAL_ACCESSES = 3;
  localparam realtime LOCAL_LIMIT = 20us;

  typedef enum int {ConcurrentEventData, ConcurrentEventRemoteRetrain,
      ConcurrentEventLocalRetrain, ConcurrentEventSleep,
          ConcurrentEventLinkDown} concurrent_event_e;

  local virtual rdi_if rdi_vif;

  `uvm_component_utils(register_access_test)

  covergroup accesses with function sample(concurrent_event_e cause, bit is_slow);
    option.per_instance = 1;
    option.comment = "what goes on besides register accesses";
    meanwhile: coverpoint cause;
    adapter: coverpoint is_slow;
    both: cross meanwhile, adapter;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    accesses = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.sideband.refusal_percent = REFUSALS_PERCENT;
    cfg.adapter_messages.refusal_percent = REFUSALS_PERCENT;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual task run_stimulus();
    routed_packet_sequence::allow_invalid_routes();
    if (requests_from_local_phy()) allow_fabric_requests();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      concurrent_event_e cause;
      bit is_slow = happens(SLOW_PERCENT);

      // Requests to the local PHY are sent in each state of a training too
      if (!std::randomize(cause) with {
        i == 0 && requests_from_local_phy() -> cause == ConcurrentEventLinkDown;
      })
        `uvm_fatal("randomize_failed", "no legal value of cause")
      `uvm_info("link_error_episode", $sformatf("%s%s", cause.name(),
          is_slow ? ", a slow Adapter" : ""), UVM_LOW)
      accesses.sample(cause, is_slow);
      cfg.adapter.gap_delay.set_range(0, is_slow ? SLOW_CLOCKS_MOST : 0);
      fork
        use_registers(env.sideband.sequencer);
        use_registers(env.adapter_messages.bus.sequencer);
        disturb(cause);
        if (happens(BAD_ROUTE_PERCENT)) send_invalid_route();
      join
      if (requests_from_local_phy()) request_from_local_phy();
      exchange_data();
    end

    // Request that was neither sent nor refused is only reported after this
    // time in Active
    #(access_refusal_checker::LONGEST_WAIT);
  endtask

  // Shared rule excludes them. They are visible only on RDI, because none
  // of them may reach the remote
  local function void allow_fabric_requests();
    sideband_opcode_e requests[] = '{SidebandOpcodeDmsRead32, SidebandOpcodeDmsWrite32,
                                     SidebandOpcodeDmsRead64,
                                     SidebandOpcodeDmsWrite64};
    foreach (requests[i])
      expected_fault_catcher::allow("sideband_packet_opcode_supported",
          $sformatf("expected an opcode in scope, actual 0b%05b", requests[i]),
          "*.env.adapter.monitor.packet_checker");
  endfunction

  local function bit requests_from_local_phy();
    return $get_initial_random_seed() % SEEDS_PER_LOCAL == 0;
  endfunction

  // PHY drops a message or completion of the local Adapter without a route
  local task send_invalid_route();
    routed_packet_sequence invalid_route_sequence =
        routed_packet_sequence::type_id::create("bad");
    #($urandom_range(PAUSE_NS_MOST) * 1ns);
    invalid_route_sequence.draw(.is_from_above(1));
    invalid_route_sequence.start(env.adapter_messages.bus.sequencer);
  endtask

  // Without a completion the sequence would never end
  local task request_from_local_phy();
    local_access_sequence access =
        local_access_sequence::type_id::create("access");
    if (!access.randomize() with {accesses == LOCAL_ACCESSES;})
      `uvm_fatal("randomize_failed", "local accesses")
    fork
      begin
        fork
          access.start(env.adapter_messages.bus.sequencer);
          #(LOCAL_LIMIT);
        join_any
        disable fork;
      end
    join
  endtask

  local task use_registers(sideband_sequencer sequencer,
                           int unsigned least = ACCESSES_LEAST,
                           int unsigned most = ACCESSES_MOST);
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    if (!access.randomize() with {accesses inside {[least:most]};})
      `uvm_fatal("randomize_failed", "accesses")
    access.start(sequencer);
  endtask

  local task disturb(concurrent_event_e cause);
    #($urandom_range(PAUSE_NS_MOST) * 1ns);
    case (cause)
      ConcurrentEventData:          send_both_ways();
      ConcurrentEventRemoteRetrain: begin
        env.remote.request_retrain();
        wait (env.remote.status.state == StatePhyRetrain);
        wait_for_link();
      end
      ConcurrentEventLocalRetrain: begin
        start_request_of(RequestRetrain);
        bring_up_link();
      end
      ConcurrentEventSleep: start_request_of($urandom_range(1) ? RequestL1 : RequestL2);
      default: begin
        end_link();

        // PHY refuses the remaining packets of the old link. The local
        // Adapter resets its credit counters after that, so none of these
        // returns an excess credit
        wait (control_vif.link_state === RESET_CODE);
        #(REFUSALS_OVER);
        env.adapter_messages.bus.sequencer.release_all();
        if (requests_from_local_phy()) request_until_link_is_up();
        else begin
          fork
            use_registers(env.adapter_messages.bus.sequencer, 1,
                          ACCESSES_WITHOUT_LINK);
          join_none
          bring_up_link();
        end
      end
    endcase
  endtask

  // PHY responds on its own in each state until the link is up
  local task request_until_link_is_up();
    bit is_up;
    fork
      begin
        bring_up_link();
        is_up = 1;
      end
      while (!is_up) begin
        request_from_local_phy();
        #($urandom_range(PAUSE_NS_MOST) * 1ns);
      end
    join
  endtask

  local task wait_for_link();
    wait (rdi_vif.pl_state_sts === StatusActive &&
          env.remote.status.state == StateActive);
    env.adapter_messages.partner.wait_for_active();
  endtask

  local task start_request_of(state_request_e goal);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.start(env.adapter.sequencer);
  endtask
endclass
