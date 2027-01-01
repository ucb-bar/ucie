// Links with open or crossed data wires, and dies forced to 8 Lanes. The link
// has to come up on the Lanes that the spec requires and carry traffic there,
// or not at all if neither half of them is whole.
class ucie_lanes_vseq extends ucie_link_vseq;
  // Time at which the wires break. The last two are after the software has
  // centered its clock, so the check of the link speed detects the break.
  typedef enum int {LanesMomentBeforeTraining, LanesMomentInTraining,
      LanesMomentInRetrain} lanes_moment_e;

  typedef struct {
    string         name;
    lanes_moment_e moment;

    // Broken wires that leave each die, by the pin of the receiver
    lanes_t broken  [NUM_DIES];
    bit     crossed [NUM_DIES];
    bit     narrow  [NUM_DIES];

    // This die sends the remote the other code for 8 good Lanes
    bit     renamed [NUM_DIES];
  } lane_case_t;

  localparam int      HALF      = UCIE_LANES / 2;
  localparam int      QUARTER   = UCIE_LANES / 4;
  localparam realtime LOOK_TIME = 10ns;

  local lane_case_t todo [$];

  `uvm_object_utils(ucie_lanes_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    choose_cases();
    foreach (todo[i]) begin
      apply(todo[i]);
      if (can_train(todo[i])) train_on(todo[i]);
      else train_in_vain(todo[i].name);
    end

    // Intact wires restore the whole width
    apply(whole("whole"));
    train_on(whole("whole"));
  endtask

  local function void choose_cases();
    int die = $urandom_range(NUM_DIES - 1);
    int remote_die = NUM_DIES - 1 - die;
    lane_case_t lane_case;
    lane_case = whole("crossed_one");
    lane_case.crossed[die] = 1;
    keep(lane_case);
    lane_case = whole("crossed_both");
    lane_case.crossed = '{default: 1};
    keep(lane_case);
    lane_case = whole("open_one");
    lane_case.broken[die] = some_of($urandom_range(1), HALF);
    keep(lane_case);

    // Each direction uses another half
    lane_case = whole("open_both");
    lane_case.broken[die] = some_of(0, HALF);
    lane_case.broken[remote_die] = some_of(1, HALF);
    keep(lane_case);
    lane_case = whole("open_crossed");
    foreach (lane_case.broken[i]) begin
      lane_case.broken[i]  = some_of($urandom_range(1), HALF);
      lane_case.crossed[i] = $urandom_range(1);
    end
    keep(lane_case);
    lane_case = whole("open_halves");
    lane_case.broken[die] = some_of(0, HALF) | some_of(1, HALF);
    keep(lane_case);

    // Half of the Lanes isn't a majority, so this link can't train either
    lane_case = whole("open_half");
    lane_case.broken[die] = $urandom_range(1) ? lanes_of(LaneMapLanes0To7) :
                                        lanes_of(LaneMapLanes8To15);
    keep(lane_case);
    lane_case = whole("narrow_one");
    lane_case.narrow[die] = 1;
    keep(lane_case);

    // Upper half is unused in this case
    lane_case             = whole("narrow_both");
    lane_case.narrow      = '{default: 1};
    lane_case.broken[die] = some_of(1, HALF);
    keep(lane_case);
    lane_case = whole("narrow_open");
    lane_case.narrow[remote_die] = 1;
    lane_case.broken[die] = some_of($urandom_range(1), QUARTER);
    keep(lane_case);
    lane_case              = whole("narrow_renamed");
    lane_case.narrow       = '{default: 1};
    lane_case.renamed[die] = 1;
    keep(lane_case);

    // Crossed wires on each half and each quarter, and on whole narrow dies
    for (int half = 0; half < 2; half++) begin
      lane_case             = whole($sformatf("reversed_x8_%0d", half));
      lane_case.crossed     = '{default: 1};
      lane_case.broken[die] = some_of(1 - half, HALF);
      keep(lane_case);
      lane_case                    = whole($sformatf("reversed_x4_%0d", half));
      lane_case.narrow[remote_die] = 1;
      lane_case.crossed            = '{default: 1};
      lane_case.broken[die]        = some_of(1 - half, QUARTER);
      keep(lane_case);
    end
    lane_case              = whole("reversed_narrow");
    lane_case.narrow       = '{default: 1};
    lane_case.crossed[die] = 1;
    keep(lane_case);
    lane_case = whole("late_one", LanesMomentInTraining);
    lane_case.broken[die] = some_of($urandom_range(1), HALF);
    keep(lane_case);
    lane_case = whole("late_both", LanesMomentInTraining);
    foreach (lane_case.broken[i]) lane_case.broken[i] = some_of($urandom_range(1), HALF);
    keep(lane_case);
    lane_case = whole("late_narrow", LanesMomentInTraining);
    lane_case.narrow[die] = 1;
    lane_case.broken[die] = some_of($urandom_range(1), QUARTER);
    keep(lane_case);
    lane_case = whole("retrain_one", LanesMomentInRetrain);
    lane_case.broken[die] = some_of($urandom_range(1), HALF);
    keep(lane_case);
    todo.shuffle();
  endfunction

  // Returns a case with straight, intact wires between two dies of 16 Lanes
  local static function lane_case_t whole(
    string name, lanes_moment_e moment = LanesMomentBeforeTraining
  );
    lane_case_t lane_case;
    lane_case.name   = name;
    lane_case.moment = moment;
    return lane_case;
  endfunction

  // Part is one case, or all cases whose names start with the same word
  local function void keep(lane_case_t lane_case);
    string words [$];
    uvm_split_string(lane_case.name, "_", words);
    if (runs(lane_case.name) || runs(words[0])) todo.push_back(lane_case);
  endfunction

  // Returns at least one Lane of a set, but never all of them
  local static function lanes_t some_of(int index, int size);
    int unsigned all = (1 << size) - 1;
    return lanes_t'($urandom_range(all - 1, 1)) << (index * size);
  endfunction

  local function bit is_narrow(lane_case_t lane_case);
    return lane_case.narrow[0] || lane_case.narrow[1];
  endfunction

  // More than half of the Lanes have to receive their own number, straight or
  // crossed, and one of the two halves has to be intact
  local function bit can_train(lane_case_t lane_case);
    int lanes = is_narrow(lane_case) ? HALF : UCIE_LANES;
    foreach (lane_case.broken[i]) begin
      int good_lanes = 0;
      for (int lane = 0; lane < lanes; lane++) good_lanes += !lane_case.broken[i][lane];
      if (good_lanes <= lanes / 2 || own_map(lane_case, i) == LaneMapNoLanes) return 0;
    end
    return 1;
  endfunction

  // Returns the Lanes that a die finds working at its transmitter
  local function lane_map_e own_map(lane_case_t lane_case, int die);
    lanes_t broken = lane_case.broken[die];
    if (is_narrow(lane_case)) begin
      if (broken[HALF-1:0] == 0)          return LaneMapLanes0To7;
      if (broken[QUARTER-1:0] == 0)       return LaneMapLanes0To3;
      if (broken[HALF-1:QUARTER] == 0)    return LaneMapLanes4To7;
      return LaneMapNoLanes;
    end
    if (broken == 0)                      return LaneMapAllLanes;
    if (broken[HALF-1:0] == 0)            return LaneMapLanes0To7;
    if (broken[UCIE_LANES-1:HALF] == 0)   return LaneMapLanes8To15;
    return LaneMapNoLanes;
  endfunction

  // Die without a bad Lane uses the report of the die that has some
  local function lane_map_e final_map(lane_case_t lane_case, int die);
    lane_map_e whole     = is_narrow(lane_case) ? LaneMapLanes0To7 : LaneMapAllLanes;
    lane_map_e local_map = own_map(lane_case, die);
    return local_map == whole ? own_map(lane_case, NUM_DIES - 1 - die) : local_map;
  endfunction

  local task apply(lane_case_t lane_case);
    `uvm_info("lanes_in_use", $sformatf(
      "%s, open wires 0x%0h and 0x%0h, crossed %b %b, forced to 8 Lanes %b %b",
      lane_case.name, lane_case.broken[0], lane_case.broken[1], lane_case.crossed[0],
          lane_case.crossed[1],
      lane_case.narrow[0], lane_case.narrow[1]), UVM_LOW)
    hold_in_reset();
    foreach (lane_case.broken[i]) begin
      cfg.link_cfg[i].link_vif.open_lanes(
        lane_case.moment == LanesMomentBeforeTraining ? lane_case.broken[i] : '0);
      cfg.link_cfg[i].link_vif.crossed    = lane_case.crossed[i];
      cfg.link_cfg[i].link_vif.crossed_x8 = is_narrow(lane_case);
      cfg.narrow[i]                       = lane_case.narrow[i];
      cfg.log[i].narrow                   = is_narrow(lane_case);
      cfg.log[i].maps_sent.delete();
    end
  endtask

  local task train_on(lane_case_t lane_case);
    int unsigned earlier [NUM_DIES];
    foreach (earlier[i]) earlier[i] = cfg.link_cfg[i].link_vif.sb_edits_made;
    fork begin
      foreach (lane_case.renamed[i]) if (lane_case.renamed[i]) begin
        automatic int die = i;
        fork
          rename_lanes(cfg.link_cfg[die].link_vif);
        join_none
      end
      if (lane_case.moment == LanesMomentInTraining)
        fork
          break_after_centering(lane_case);
        join_none
      train_links(1);
      if (lane_case.moment == LanesMomentInRetrain && links_up()) retrain_on(lane_case);
      disable fork;
    end join
    foreach (lane_case.renamed[i]) if (lane_case.renamed[i]) begin
      cfg.link_cfg[i].link_vif.drop_edit();
      if (cfg.link_cfg[i].link_vif.sb_edits_made == earlier[i])
        `uvm_error("renamed_case",
          "expected another code on the wires, actual none")
    end
    check_rate();
    for (int die = 0; die < NUM_DIES; die++) check_maps(lane_case, die, cfg.log[die]);
    if (!check_link_up({"with ", lane_case.name})) return;
    for (int die = 0; die < NUM_DIES; die++) check_width(lane_case, die);
    fork
      // TileLink words leave most bits at zero, even on whole Lanes
      begin
        send_traffic();
        send_words();
      end
      for (int die = 0; die < NUM_DIES; die++) check_drivers(lane_case, die);
    join
  endtask

  local task retrain_on(lane_case_t lane_case);
    int asks = $urandom_range(NUM_DIES - 1);
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
      break_after_centering(lane_case);
    join
  endtask

  local task break_after_centering(lane_case_t lane_case);
    int unsigned earlier [NUM_DIES];
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStateDataTrainVref);
    while (cfg.log[0].visits(LtsmStateDataTrainVref) == earlier[0] ||
           cfg.log[1].visits(LtsmStateDataTrainVref) == earlier[1]) #(LOOK_TIME);
    foreach (lane_case.broken[i]) begin
      cfg.link_cfg[i].link_vif.open_lanes(lane_case.broken[i]);
      cfg.log[i].maps_sent.delete();
    end
  endtask

  // Changes 011b to 001b on the wires during the whole training
  local task rename_lanes(virtual link_if link_vif);
    sb_edit_t edit = '0;
    lane_map_e turned = lane_map_e'(LaneMapAllLanes ^ LaneMapLanes0To7);
    edit.match = sb_packet::match_message(sb_packet::OP_MSG,
                                          16'hA514);
    edit.care  = sb_packet::message_bits();
    edit.flip[sb_packet::INFO_BIT +: $bits(lane_map_e)] = turned;
    edit.flip[sb_packet::CP_BIT] = 1;
    forever begin
      link_vif.edit_packet(edit);
      while (link_vif.sb_edits_asked != link_vif.sb_edits_made) #(LOOK_TIME);
    end
  endtask

  local task check_width(lane_case_t lane_case, int die);
    ucie_width_seq seq            = ucie_width_seq::type_id::create("seq");
    train_log      log            = cfg.log[die];
    lane_map_e     final_lane_map = final_map(lane_case, die);
    lanes_t        remote_die     = lanes_of(final_map(lane_case, NUM_DIES - 1 - die));
    int            code;

    // Codes of the register are 0 for 4 Lanes, 1 for 8 and 2 for 16
    code = $clog2($countones(lanes_of(final_lane_map)) / QUARTER);
    start_on(die, seq);
    if (seq.width_code != code || seq.reversed != lane_case.crossed[die] ||
        seq.lane_map != remote_die)
      `uvm_error("link_width", $sformatf(
        {"expected width code %0d, reversal %b and Lanes 0x%0h on %s with %s, ",
         "actual %0d, %b and 0x%0h"}, code, lane_case.crossed[die], remote_die, log.get_name(),
        lane_case.name, seq.width_code, seq.reversed, seq.lane_map))
  endtask

  // Die first reports the Lanes that it tested itself. Once the remote
  // receives on only half of the Lanes, the other half fails in this die as
  // well. A break found during MBTRAIN takes a second pass for this.
  local function void check_maps(lane_case_t lane_case, int die, train_log log);
    lane_map_e first = own_map(lane_case, die), last = final_map(lane_case, die);
    if (log.maps_sent.size() == 0) begin
      `uvm_error("lane_map_missing", $sformatf(
        "expected %s to name its Lanes with %s", log.get_name(), lane_case.name))
      return;
    end
    foreach (log.maps_sent[i])
      if (!is_right_map(lane_case, log.maps_sent[i], i == 0 ? first : last))
        `uvm_error("lane_map_named", $sformatf(
          "expected %s to name Lanes %b with %s, message %0d names %b",
          log.get_name(), i == 0 ? first : last, lane_case.name, i,
          log.maps_sent[i]))
    if (!is_right_map(lane_case, log.maps_sent[$], last))
      `uvm_error("lane_map_end", $sformatf(
        "expected %s to end with Lanes %b with %s, it named %b",
        log.get_name(), last, lane_case.name, log.maps_sent[$]))
  endfunction

  // Link of 8 working Lanes has two valid codes. One means Lanes 0 to 7 and
  // the other means all Lanes, and the spec allows both.
  local function bit is_right_map(
    lane_case_t lane_case, lane_map_e sent, lane_map_e wanted
  );
    if (is_narrow(lane_case) && wanted == LaneMapLanes0To7)
      return sent inside {LaneMapLanes0To7, LaneMapAllLanes};
    return sent == wanted;
  endfunction

  // Checks that the transmitters of unused Lanes are off
  local task check_drivers(lane_case_t lane_case, int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    lanes_t         used     = lanes_of(final_map(lane_case, die));
    lanes_t         released;
    if (!cfg.shows_released_lanes()) return;
    if (lane_case.crossed[die] && is_narrow(lane_case))
      used[HALF-1:0] = {<<{used[HALF-1:0]}};
    else if (lane_case.crossed[die]) used = {<<{used}};
    #(1us);
    foreach (released[i]) released[i] = link_vif.tx_data[i] === 1'bz;
    if ((released | used) != '1)
      `uvm_error("lane_pins_on", $sformatf(
        "expected the pins of Lanes out of use on %s off with %s, 0x%0h are on",
        ucie_env_cfg::die_name(die), lane_case.name, ~(released | used)))
  endtask
endclass
