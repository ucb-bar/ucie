// Injects an exact number of errors on one Lane while the link checks its
// speed. Up to the threshold of software the link keeps its width, and with one
// more error it drops the half with that Lane. A Lane that the receiver
// excludes from the comparison never reduces the width.
//
// Remote may also request one count of all Lanes together, in which errors
// on several Lanes in the same UI count as one. The answer still contains the
// good Lanes, so the link has to get the same width as in the other mode. The
// design never requests that mode, so the testbench changes its request on the
// wire.
class ucie_threshold_vseq extends ucie_link_vseq;
  localparam int HALF = UCIE_LANES / 2;

  // Errors start shortly after the beginning of the pattern, one in every
  // group of 8 UI. The highest threshold has to fit into the 4K UI of one test.
  localparam int      FIRST      = 8;
  localparam int      MOST       = 400;
  localparam int      SOME_WORDS = 64;
  localparam realtime LOOK_TIME  = 10ns;

  // Error starts this far into a UI, so that its ends are clear of the edges
  // of the data and of the clock
  localparam real     INTO_UI    = 0.1;

  // Register codes for a link of 8 and of 16 Lanes
  localparam int CODE_X8  = 1;
  localparam int CODE_X16 = 2;

  // Fields of a test request and its answer with the kind of comparison and
  // the result of all Lanes together
  localparam logic [15:0] REQUEST       = 16'h8501;
  localparam int          AGGREGATE_BIT = 59;
  localparam int          TOGETHER_BIT  = 4;

  // Lanes with errors in a test of all together
  localparam int          SPOILED       = 2;

  `uvm_object_utils(ucie_threshold_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int unsigned allowed [$] = '{0, 1, $urandom_range(30, 2),
                                 $urandom_range(MOST, 100)};
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    judge_width_here();
    num_words = SOME_WORDS;
    if (runs("errors")) foreach (allowed[i]) begin
      try_errors(allowed[i], allowed[i]);
      try_errors(allowed[i], allowed[i] + 1);
    end
    if (runs("aggregate")) foreach (allowed[i]) begin
      try_errors(allowed[i], allowed[i], 1);
      try_errors(allowed[i], allowed[i] + 1, 1);
    end
    if (runs("mask")) begin
      try_open_wire(1);
      try_open_wire(0);
    end
    set_limits(0, 0, '0);
    set_limits(1, 0, '0);
  endtask

  local task set_limits(int die, int unsigned lane_errors, lanes_t masked);
    ucie_test_limits_seq seq = ucie_test_limits_seq::type_id::create("seq");
    seq.lane_errors = lane_errors;
    seq.masked      = masked;
    start_on(die, seq);
  endtask

  // Die that sends the pattern also sets the limit for it
  local task try_errors(
    int unsigned allowed, int unsigned errors, bit aggregate = 0
  );
    int     die           = $urandom_range(NUM_DIES - 1);
    int     lane          = $urandom_range(UCIE_LANES - 1);
    bit     keeps         = errors <= allowed;
    lanes_t failing_lanes = 1 << lane;
    string  description;

    // All of them are in one half, as the link would otherwise have no Lanes
    // left
    while (aggregate && $countones(failing_lanes) < SPOILED)
      failing_lanes[(lane / HALF) * HALF + $urandom_range(HALF - 1)] = 1;
    description = $sformatf("%0d errors on Lanes %h out of %s, %0d allowed%s", errors,
                     failing_lanes, ucie_env_cfg::die_name(die), allowed,
                     aggregate ? " on all together" : "");
    hold_in_reset();
    set_limits(die, allowed, '0);
    set_limits(NUM_DIES - 1 - die, 0, '0);
    fork
      train_links(1);
      if (errors > 0) spoil_lanes(die, failing_lanes, errors);
      check_answer(description, die, errors > 0 && !keeps ? failing_lanes : '0, aggregate);
    join
    check_width(description, lane, keeps);
    if (links_up()) send_traffic();
  endtask

  // Mask is a setting of the die that receives
  local task try_open_wire(bit masked);
    int    die         = $urandom_range(NUM_DIES - 1);
    int    lane        = $urandom_range(UCIE_LANES - 1);
    string description = $sformatf("Lane %0d out of %s open", lane,
                             ucie_env_cfg::die_name(die));
    if (masked) description = {description, " and masked"};
    hold_in_reset();
    set_limits(die, 0, '0);
    set_limits(NUM_DIES - 1 - die, 0, masked ? 1 << lane : '0);
    fork
      train_links(1);
      begin
        wait_for_next(die, LtsmStateDataTrainVref);
        cfg.link_cfg[die].link_vif.open_lanes(1 << lane);
      end
    join
    check_width(description, lane, masked);
    cfg.link_cfg[die].link_vif.open_lanes('0);
  endtask

  local task wait_for_next(int die, ltsm_state_e state);
    int unsigned earlier = cfg.log[die].visits(state);
    while (cfg.log[die].visits(state) == earlier) #(LOOK_TIME);
  endtask

  // Answer to the first test at speed, the one with the errors
  local task check_answer(string description, int die, lanes_t failing_lanes, bit aggregate);
    virtual link_if link_vif      = cfg.link_cfg[die].link_vif;
    train_log       log           = cfg.log[die];
    realtime        start;
    logic [63:0]    passing_lanes = lanes_t'(~failing_lanes);
    logic [15:0]    info;
    wait_for_next(die, LtsmStateLinkSpeed);
    start = $realtime;
    if (aggregate) begin
      sb_edit_t edit = '0;
      edit.match                    = sb_packet::match_message(sb_packet::OP_MSG_DATA, REQUEST);
      edit.care                     = sb_packet::message_bits();
      edit.data_flip[AGGREGATE_BIT] = 1;
      edit.flip[sb_packet::DP_BIT]  = 1;
      cfg.aggregate[die]            = 1;
      link_vif.edit_packet(edit);
    end
    while (!log.arrived_since(train_log::TX_RESULTS, start) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    cfg.aggregate[die] = 0;
    if (!log.arrived_since(train_log::TX_RESULTS, start) ||
        link_vif.sb_edits_asked != link_vif.sb_edits_made) begin
      `uvm_error("test_result_none",
        {"expected an answer to the test with ", description})
      link_vif.drop_edit();
      return;
    end
    info = log.last_results.msginfo();
    if (log.last_results.data !== passing_lanes || info[TOGETHER_BIT] !== (failing_lanes == 0))
      `uvm_error("test_result_lanes", $sformatf(
        "expected good Lanes 0x%0h, all together %b, with %s, actual 0x%0h and %b", passing_lanes,
        failing_lanes == 0, description, log.last_results.data, info[TOGETHER_BIT]))
  endtask

  local task spoil_lanes(int die, lanes_t failing_lanes, int unsigned errors);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    realtime        ui       = 1000ns / (rate_gts(cfg.rate) * 1000.0);
    wait_for_next(die, LtsmStateLinkSpeed);
    repeat (FIRST) @(posedge link_vif.tx_valid);

    // Die's clock differs slightly from the testbench's, so each error is
    // aligned to its group. Otherwise one of many falls between two samples.
    repeat (errors) begin
      @(posedge link_vif.tx_valid);
      #(INTO_UI * ui);
      link_vif.noise = failing_lanes;
      #(ui);
      link_vif.noise = '0;
    end
  endtask

  local task check_width(string description, int lane, bit keeps);
    int     code = keeps ? CODE_X16 : CODE_X8;
    lanes_t used = keeps ? '1 : lane < HALF ? lanes_of(LaneMapLanes8To15) :
                                              lanes_of(LaneMapLanes0To7);
    `uvm_info("error_threshold", description, UVM_LOW)
    check_rate();
    if (!check_link_up({"with ", description})) return;
    for (int die = 0; die < NUM_DIES; die++) begin
      ucie_width_seq seq = ucie_width_seq::type_id::create("seq");
      start_on(die, seq);
      if (seq.width_code != code || seq.lane_map != used)
        `uvm_error("error_threshold", $sformatf(
          "expected width code %0d and Lanes 0x%0h on %s with %s, actual %0d and 0x%0h",
          code, used, ucie_env_cfg::die_name(die), description, seq.width_code,
          seq.lane_map))
    end
  endtask
endclass
