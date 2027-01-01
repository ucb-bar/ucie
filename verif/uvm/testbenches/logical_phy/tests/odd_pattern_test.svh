// Remote's pattern starts a training only if it arrives twice in a row,
// both times in RESET after RDI returned from the old link. This test sends a
// single pattern, two patterns with a complete or partial packet between them,
// or one from before RDI returned. training_trigger_checker checks the design.
// With only a partial pattern or packet between them the design starts too
// early, which is a known deviation and counted there
class odd_pattern_test extends link_up_test;
  localparam int unsigned ROUNDS = 2;
  localparam int unsigned REST_NS_MOST = 3000;
  localparam logic [3:0] RESET_CODE = 0;

  // Duration of a pattern with the low time after it
  localparam realtime PATTERN_OVER = 200ns;

  // Chosen for this testbench, because the spec has no value for the start
  localparam realtime LONGEST_START = 1us;

  typedef enum int {PatternBreakSinglePattern, PatternBreakPacketBetween,
      PatternBreakPartialPacketBetween,
                PatternBreakPartialPatternBetween, PatternBreakPatternBeforeStart} pattern_break_e;

  // Shared monitor can't detect that a word was truncated on purpose
  local sideband_cut_watch sideband_cuts;

  `uvm_component_utils(odd_pattern_test)

  covergroup oddities with function sample(pattern_break_e start_irregularity, bit has_started);
    option.per_instance = 1;
    option.comment = "patterns of the remote that are no start";
    kind: coverpoint start_irregularity;
    starts: coverpoint has_started {bins no = {0};}
    both: cross kind, starts {
      ignore_bins known =
          binsof(kind) intersect {PatternBreakPartialPacketBetween,
                                  PatternBreakPartialPatternBetween};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    oddities = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
    cfg.remote.starts_training = 0;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sideband_cuts = sideband_cut_watch::type_id::create("sideband_cuts", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    cut_message_catcher catcher =
        cut_message_catcher::type_id::create("catcher");
    super.connect_phase(phase);
    env.sideband.packet_port.connect(sideband_cuts.analysis_export);
    catcher.watch = sideband_cuts;
    uvm_report_cb::add(null, catcher);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (ROUNDS)
      for (int unsigned i = 0; i < oddities_in_all(); i++)
        send_irregular_start(pattern_break_e'(i));
    judge_known_starts();
  endtask

  // Otherwise this test would no longer show the known deviation
  local function void judge_known_starts();
    if (env.training_triggers.known_on_cut_pattern == 0 ||
        env.training_triggers.known_on_cut_packet == 0)
      `uvm_error("defined_start_reqs_seen", $sformatf(
          "expected a start on each kind of piece, actual %0d and %0d",
          env.training_triggers.known_on_cut_pattern,
          env.training_triggers.known_on_cut_packet))
  endfunction

  local function int unsigned oddities_in_all();
    pattern_break_e first;
    return first.num();
  endfunction

  local task send_irregular_start(pattern_break_e start_irregularity);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    bit has_started;
    string local_action;
    env.remote.hold_in_reset(1);
    change.goal = RequestLinkReset;
    change.start(env.adapter.sequencer);
    wait (control_vif.link_state === RESET_CODE &&
          env.remote.status.state == StateReset);
    if (start_irregularity == PatternBreakPatternBeforeStart) send_pattern();
    rest();
    leave_to_reset();
    rest();
    send_pattern();
    case (start_irregularity)
      PatternBreakPacketBetween: begin
        env.remote.messages.send(SidebandMsgSbInitOutOfReset);
        send_pattern();
      end
      PatternBreakPartialPacketBetween: begin
        fork
          env.remote.power.cut_within(.has_data(0));
          env.remote.messages.send(SidebandMsgSbInitOutOfReset);
        join
        go_on();
      end
      PatternBreakPartialPatternBetween: begin
        fork
          env.remote.power.cut_within_pattern(.is_first(1));
          env.remote.messages.send_pattern();
        join
        go_on();
      end
      default: ;
    endcase
    #(cfg.reset_minimum() * logical_phy_config::CLOCK_PERIOD + LONGEST_START);
    has_started = control_vif.link_state !== RESET_CODE;
    oddities.sample(start_irregularity, has_started);
    local_action = has_started ? "started" : "waited";
    `uvm_info("link_error_episode", $sformatf("%s, the design has %s", start_irregularity.name(),
                                   local_action), UVM_LOW)
    env.remote.hold_in_reset(0);
    start_training();
    bring_up_link();
    exchange_data();
  endtask

  local task rest();
    #($urandom_range(REST_NS_MOST) * 1ns);
  endtask

  local task send_pattern();
    env.remote.messages.send_pattern();
    env.remote.messages.wait_until_sent();
    #(PATTERN_OVER);
  endtask

  // The rest of the word has ended before the remote drives its wires again
  local task go_on();
    env.remote.messages.wait_until_sent();
    #(PATTERN_OVER);
    env.remote.power.restore();
    sideband_cuts.cuts[SidebandDirectionFromRemote] = 1;
    rest();
    send_pattern();
  endtask
endclass
