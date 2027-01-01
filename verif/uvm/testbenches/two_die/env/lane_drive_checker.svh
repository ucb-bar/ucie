// Checks which Lanes a die drives. From the first use of the data Lanes to the
// end of ACTIVE no transmitter may stop driving its Lane, not even between two
// states. There are two exceptions. In the calibration of the transmitters all
// of them have to stop, and in ACTIVE Track has to stop and idle data may.
// Before the first use, and again after a link that went down, all of them have
// to be off.
class lane_drive_checker extends uvm_subscriber #(lane_drive_item);
  typedef bit [LINK_DRIVER_GROUPS-1:0] groups_t;

  // Bits of the Lane groups, data first
  localparam groups_t DATA  = 1;
  localparam groups_t TRACK = 4;

  // Unsized, as VCS doesn't find a string built at run time in a sized array
  localparam string BEFORE_USE [] = '{
    "SBINIT done req", "MBINIT.PARAM configuration req"};
  localparam string FIRST_USE   = "MBINIT.REVERSALMB init req";
  localparam string CAL_ENTRY   = "MBTRAIN.SPEEDIDLE done resp";
  localparam string REPAIR_EXIT = "MBTRAIN.REPAIR end resp";
  localparam string CAL_REQUEST = "MBTRAIN.TXSELFCAL Done req";
  localparam string CAL_EXIT    = "MBTRAIN.TXSELFCAL Done resp";
  localparam string RETRAIN     = "PHYRETRAIN.retrain start resp";
  localparam string ACTIVE      = "LinkMgmt.RDI.Rsp.Active";
  localparam string IN_ACTIVE   = "LinkMgmt.Adapter0.Rsp.Active";
  localparam string LANE_MAP    = "MBINIT.REPAIRMB apply degrade req";
  localparam string GO_RESET    = "LinkMgmt.RDI.Req.LinkReset";
  localparam string GO_DISABLED = "LinkMgmt.RDI.Req.Disable";

  // Retrain that starts with the calibration
  localparam logic [2:0] FROM_TXSELFCAL = 3'b001;

  localparam realtime LOOK_TIME = 10ns;

  // Log follows the wires, which show a state later than the die enters it
  localparam realtime LOG_ERROR = 1us;

  // State changes with symmetrical answers
  typedef enum int {LaneChangeToCal, LaneChangeFromCal, LaneChangeToActive,
      LaneChangeNone} lane_change_e;

  uvm_analysis_imp_packet_out #(sb_packet, lane_drive_checker)
    packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, lane_drive_checker)
    packet_in_export;

  ucie_env_cfg cfg;

  // Log of the die that drives these Lanes
  train_log    log;

  local groups_t all_groups_off = '1;
  local bit      in_use;
  local realtime use_start;
  local bit      calibrating;
  local bit      active;

  // Die has found no working data Lane, so no Lane is in use
  local bit          no_lanes;

  // Time at which the last answer of a change was completely on the wires
  local realtime     answer_end;

  // End of the die's last packet of any kind
  local realtime packet_end;
  local bit      sent     [lane_change_e];
  local bit      received [lane_change_e];

  // Remote's answer had arrived when a TRAINERROR request overtook the
  // die's own answer
  local bit          arrived_before_end [lane_change_e];
  local int unsigned calibrations;

  `uvm_component_utils(lane_drive_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  function void write(lane_drive_item t);
    groups_t let_go = t.groups_off() & ~all_groups_off;
    take_lost();
    all_groups_off = t.groups_off();
    let_go &= ~may_let_go();
    if (let_go != 0) begin
      automatic groups_t groups = let_go;
      automatic realtime moment = t.drive.moment;
      automatic string   state  = log.state().name();
      fork
        judge(groups, moment, state);
      join_none
    end
  endfunction

  // Die changes state once its last answer is in the sideband queue, so the
  // wires can show the answer later, after other waiting packets. While packets
  // follow each other directly the queue isn't empty yet.
  local task judge(groups_t let_go, realtime moment, string state);
    while (answer_end < moment &&
           ($realtime < moment + cfg.sb_queue_time ||
            $realtime < packet_end + cfg.sb_queue_time)) begin
      #(LOOK_TIME);
      take_lost();
    end
    if (answer_end >= moment) let_go &= ~may_let_go();
    if (let_go != 0)
      `uvm_error("lane_released", $sformatf(
        "expected every Lane driven, the transmitters of %s were released in %s",
        names(let_go), state))
  endtask

  // If a test removes the answer afterwards, the die still continues as after
  // any other answer
  function void take_lost();
    virtual link_if link_vif = cfg.link_cfg[log.die_index].link_vif;
    while (link_vif.sb_lost.size() > 0) begin
      sb_packet packet = sb_packet::type_id::create("packet");
      packet.header = link_vif.sb_lost.pop_front().header;
      if (!packet.is_message()) continue;
      follow_sent(packet);
      log.note_lost(packet.msg_name());
    end
  endfunction

  local function void follow_sent(sb_packet packet);
    lane_change_e change = change_of(packet);
    sent[change] = 1;
    follow(packet, change);
  endfunction

  // Every run keeps the remote's receivers terminated at all rates, which is
  // the reset value of the registers. An unterminated link holds its Lanes.
  local function groups_t may_let_go();

    // Software can also end the link with a reset, which no message shows
    if (!cfg.shows_released_lanes() || !in_use || calibrating ||
        log.reset_time > use_start || is_given_up()) return '1;

    // Message that makes the link active can be among the removed ones
    if (log.cut_off && log.state() == LtsmStateLinkInit) return DATA | TRACK;
    if (no_lanes) return DATA;
    return active ? DATA | TRACK : '0;
  endfunction

  // No message shows how a die leaves a training without responses. It stays in
  // its state for one full timeout and then waits as long for an answer.
  local function bit is_given_up();
    return log.cut_off && log.steps.size() > 0 &&
           $realtime - log.steps[$].start > 2 * cfg.state_time - LOG_ERROR;
  endfunction

  function void write_packet_out(sb_packet packet);
    string name = packet.msg_name();
    take_lost();
    packet_end = $realtime;
    if (!packet.is_message()) return;

    // Die sends these two messages well after it has changed state
    if (name == CAL_REQUEST) begin
      calibrations++;
      check_off('1, "TXSELFCAL");
    end
    if (name == IN_ACTIVE) check_off(TRACK, "ACTIVE");

    // No transmitter drives the Lanes from the reset to the first test of the
    // clock
    if (name inside {BEFORE_USE}) check_off('1, log.state().name());
    if (name == LANE_MAP && lane_map_e'(packet.msginfo()) == LaneMapNoLanes) begin
      no_lanes   = 1;
      answer_end = $realtime;
    end
    follow_sent(packet);
  endfunction

  function void write_packet_in(sb_packet packet);
    lane_change_e change;
    take_lost();
    if (!packet.is_message()) return;
    change = change_of(packet);
    received[change] = 1;
    follow(packet, change);
  endfunction

  local function lane_change_e change_of(sb_packet packet);
    case (packet.msg_name())
      CAL_ENTRY,
      REPAIR_EXIT: return LaneChangeToCal;
      CAL_EXIT:    return LaneChangeFromCal;
      ACTIVE:      return LaneChangeToActive;
      RETRAIN:     if (packet.msginfo() == FROM_TXSELFCAL) return LaneChangeToCal;
      default:     ;
    endcase
    return LaneChangeNone;
  endfunction

  local function void follow(sb_packet packet, lane_change_e change);
    string name = packet.msg_name();
    if (change != LaneChangeNone && sent.exists(change) && received.exists(change)) begin
      sent.delete(change);
      received.delete(change);
      calibrating = change == LaneChangeToCal;
      active      = change == LaneChangeToActive;
      answer_end  = $realtime;
    end

    // Die that has received the remote's request and answer enters the next
    // state. It may stop driving there while its own answer still waits in the
    // queue. The request that ends the training can overtake this answer. If
    // the remote's answer is missing or the die's own is never sent, this
    // remains an error.
    if (!in_use && sent.exists(change) && arrived_before_end.exists(change))
    begin
      arrived_before_end.delete(change);
      answer_end = $realtime;
    end
    if (name == FIRST_USE && !in_use) begin
      in_use   = 1;
      no_lanes = 0;
      arrived_before_end.delete();
      use_start = $realtime;
    end
    if (train_log::starts_with(name, "PHYRETRAIN")) active = 0;
    if (train_log::starts_with(name, "SBINIT") ||
        train_log::starts_with(name, "TRAINERROR") ||
        name inside {GO_RESET, GO_DISABLED}) begin
      if (in_use) arrived_before_end = received;
      in_use = 0;
      active = 0;

      // Clears a half change that the end of the link cut short. Otherwise the
      // change of the next training would count from its first message
      sent.delete();
      received.delete();
    end
  endfunction

  local function void check_off(groups_t groups, string state);
    if (!cfg.shows_released_lanes() || (groups & ~all_groups_off) == 0) return;
    `uvm_error("lane_driven", $sformatf(
      "expected the transmitters of %s off in %s, %s still drive",
      names(groups), state, names(groups & ~all_groups_off)))
  endfunction

  local static function string names(groups_t groups);
    string all [LINK_DRIVER_GROUPS] = '{
      "data", "Valid", "Track", "clock P", "clock N"};
    string text = "";
    foreach (all[i]) if (groups[i]) text = {text, text == "" ? "" : ", ", all[i]};
    return text;
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("lane_drive", cfg.shows_released_lanes() ? $sformatf(
      "transmitters looked at in %0d calibrations", calibrations) :
      "this PHY's wires can't show a transmitter that is off", UVM_LOW)
  endfunction
endclass
