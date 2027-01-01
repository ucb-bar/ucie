// The remote requests an exit from Active while the local Adapter asserts
// lp_linkerror, before, with or after the request. The local Adapter is slow
// with lp_stallack, so the stall may last much longer than the link. LinkError
// has priority over the request, which then gets no response
class late_request_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 14;

  // Cycles from the end of the request on the wire to lp_linkerror. RDI needs
  // about 24 cycles to enter LinkError, and the remote may send requests until
  // it has received the design's LinkError request, so the early limit lets the
  // request arrive during LinkError. The design needs a few cycles to process
  // the request, which defines the late limit. The earliest value is the start
  // of the request, 64 UI of 1.25 ns before its end
  localparam int EARLIEST = -64;
  localparam int LATEST = 20;

  // Request has arrived, and the design hasn't acted on either event yet
  localparam int unsigned CLOSE = 6;

  // RDI enters LinkError when the request reaches it
  localparam int MEET_LEAST = 6;
  localparam int MEET_MOST = 24;

  // Half of the episodes use each distance around the coincidence with each
  // request, so that 24 consecutive seeds cover all of them
  localparam int WALK_FROM = -MEET_MOST - 1;
  localparam int unsigned WALK_DISTANCES = MEET_MOST + 13;
  localparam int unsigned REQUESTS = 3;
  localparam sideband_msg_e WALK_REQUESTS[REQUESTS] = '{
      SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
      SidebandMsgLinkMgmtRdiReqDisable};
  local int unsigned episode;

  // Longer than LinkError lasts in this run, in cycles of the data clock
  localparam int unsigned HOLD_CLOCKS_MOST = 2 * SHORT_TIMEOUT;

  // No message is in transmission when the request starts
  localparam realtime QUIET = 2us;
  localparam realtime PACKET_TIME = 80ns;
  localparam realtime CLOCK_PERIOD = logical_phy_config::CLOCK_PERIOD;

  local virtual rdi_if rdi_vif;
  local virtual sideband_serial_if from_remote_vif;
  local slow_stall_driver driver;
  local exit_watch watch;

  `uvm_component_utils(late_request_test)

  covergroup requests with function sample(sideband_msg_e request,
                                           int clocks, bit is_stalled,
                                           bit is_late);
    option.per_instance = 1;
    option.comment = "RDI-LE-03, a request of the remote close to lp_linkerror";
    asked: coverpoint request {
      bins requests[] = {SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
                         SidebandMsgLinkMgmtRdiReqDisable};
    }
    distance: coverpoint clocks {
      bins long_before = {[EARLIEST-5:-MEET_MOST-1]};
      bins before_crossing[] = {[-MEET_MOST:-1]};
      bins close[] = {[0:10]};
      bins behind = {[11:LATEST+5]};
    }
    stalled: coverpoint is_stalled;
    in_linkerror: coverpoint is_late;
    late_ones: cross asked, in_linkerror;
    moments: cross asked, distance;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    requests = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        slow_stall_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif) ||
        !uvm_config_db #(virtual sideband_serial_if)::get(
            this, "", "from_remote", from_remote_vif))
      `uvm_fatal("missing_interface", "an interface of the testbench is missing")
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      break_with_request();
      bring_up_link();
      exchange_data();
    end
  endtask

  local task break_with_request();
    sideband_msg_e request;
    int distance;
    bit is_late;
    realtime ends_at;
    bit is_stalled;
    if (!std::randomize(request) with {
      request inside {SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
                      SidebandMsgLinkMgmtRdiReqDisable};
    })
      `uvm_fatal("randomize_failed", "no legal value of request")
    case ($urandom_range(2))
      0: distance = $urandom_range(CLOSE);
      1: distance = -int'($urandom_range(MEET_MOST, MEET_LEAST));
      default:
        distance = int'($urandom_range(LATEST - EARLIEST)) + EARLIEST;
    endcase
    if (episode % 2 == 1) begin
      int unsigned turn = $get_initial_random_seed() * (EPISODES / 2) +
                          episode / 2;
      request = WALK_REQUESTS[turn % REQUESTS];
      distance = WALK_FROM + int'(turn / REQUESTS % WALK_DISTANCES);
    end
    episode++;
    driver.stall_delay.set_range(0, $urandom_range(HOLD_CLOCKS_MOST));
    #(QUIET);
    watch.start_over();
    fork
      env.remote.request_state(request);
    join_none
    @(posedge from_remote_vif.strobe);
    ends_at = $realtime + PACKET_TIME;
    #(PACKET_TIME + distance * CLOCK_PERIOD);
    driver.breaks_link = 1;
    @(posedge rdi_vif.lp_linkerror);
    distance = $rtoi(($realtime - ends_at) / CLOCK_PERIOD);
    wait (rdi_vif.pl_state_sts === StatusLinkError);
    is_stalled = rdi_vif.pl_stallreq === 1;
    is_late = $realtime < ends_at;
    `uvm_info("late_req", $sformatf("%s, lp_linkerror after %0d clocks%s%s",
        request.name(), distance, is_stalled ? ", in a stall" : "",
        is_late ? ", in LinkError" : ""), UVM_LOW)
    requests.sample(request, distance, is_stalled, is_late);
    wait (env.remote.status.state == StateReset);
    env.scoreboard.to_remote.forget();
    env.scoreboard.from_remote.forget();
    wait (rdi_vif.pl_state_sts !== StatusLinkError || rdi_vif.pl_stallreq === 0);
    repeat (2) @(rdi_vif.monitor_transmit_cb);
    wait (rdi_vif.pl_stallreq === 0);
    driver.answer_as_usual();
  endtask
endclass
