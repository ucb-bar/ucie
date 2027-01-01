// Arrival time of the remote's last completion
class completion_watch extends uvm_subscriber #(sideband_packet);
  realtime last_seen;

  `uvm_component_utils(completion_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    if (!t.is_clock_pattern && t.direction == SidebandDirectionFromRemote &&
        is_completion(t.opcode)) last_seen = $realtime;
  endfunction
endclass

// Remote stays in TRAINERROR, where its Adapter still completes requests
// that the local Adapter sent in LinkError. Those completions have to reach the
// local Adapter. One more completion is timed to arrive when the design enters
// RESET, and it may be lost there. forwarding_checker checks both, and that no
// old completion appears in the next link
class late_completion_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned RESET_CLOCKS = 12000;
  localparam int unsigned LINKERROR_CLOCKS = 2000;
  localparam realtime REMOTE_RESTS = 6us;
  localparam int unsigned ROUNDS = 10;

  // Time from the end of the late completion to the design's RESET
  localparam int unsigned GAP_NS_MOST = 60;

  // Same value as in forwarding_checker
  localparam int unsigned WAY_UP_NS = 25;
  localparam realtime FIRST_LEAD = 600ns;
  localparam realtime LEAD_MOST = 1us;
  localparam realtime STEP = 100ns;
  localparam logic [3:0] RESET_CODE = 0;

  local completion_watch completions;
  local realtime lead = FIRST_LEAD;
  local bit is_up;

  `uvm_component_utils(late_completion_test)

  covergroup late with function sample(int gap);
    option.per_instance = 1;
    option.comment = "ns from the end of a completion to the design's RESET";
    before_reset: coverpoint gap {
      bins on_its_way = {[0:WAY_UP_NS]};
      bins in_time = {[WAY_UP_NS + 1:1000]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    late = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.remote.rest_in_trainerror = REMOTE_RESTS;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    completions = completion_watch::type_id::create("completions", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(completions.analysis_export);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    write_timers(SHORT_TIMEOUT, SHORT_TIMEOUT, RESET_CLOCKS, LINKERROR_CLOCKS);
    repeat (ROUNDS) end_beside_accesses();
  endtask

  local task end_beside_accesses();
    realtime wanted = $urandom_range(GAP_NS_MOST) * 1ns;
    realtime down_at;
    realtime request_time;
    realtime gap;
    is_up = 0;
    fork
      take_link_down();
    join_none
    wait (rdi_vif.pl_state_sts === StatusLinkError);
    down_at = $realtime;
    ask(2);
    fork
      begin
        bring_up_link();
        is_up = 1;
      end
    join_none
    #(down_at + LINKERROR_CLOCKS * logical_phy_config::CLOCK_PERIOD - lead -
      $realtime);
    request_time = $realtime;
    ask(1);
    wait (control_vif.link_state === RESET_CODE);
    gap = $realtime - completions.last_seen;
    `uvm_info("link_error_episode", $sformatf(
        "the last completion ended %0t before RESET, aimed at %0t", gap,
        wanted), UVM_LOW)
    late.sample(int'(gap / 1ns));

    // Completion after RESET wasn't received before it
    if (completions.last_seen > request_time) lead += wanted - gap;
    else lead += STEP;
    if (lead > LEAD_MOST) lead = FIRST_LEAD;
    wait (is_up);
    env.adapter_messages.bus.sequencer.release_all();
    exchange_data();
  endtask

  // In LinkError no thread waits for the completions
  local task ask(int unsigned reads);
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    if (!access.randomize() with {accesses == reads;})
      `uvm_fatal("randomize_failed", "accesses")
    access.only_reads = 1;
    fork
      access.start(env.adapter_messages.bus.sequencer);
    join_none
  endtask
endclass
