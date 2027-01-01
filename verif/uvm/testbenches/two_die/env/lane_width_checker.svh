// Compares the Lanes that a die reports as working with the ones it can use.
// All Lanes work unless a test opened some, so a link must not become narrow
// for any other reason.
class lane_width_checker extends uvm_subscriber #(sb_packet);
  localparam string FIRST_NAMED = "MBINIT.REPAIRMB apply degrade req";
  localparam string NAMED_AGAIN = "MBTRAIN.REPAIR Apply degrade req";

  // After this message a die first reports the Lanes that it tested itself
  localparam string STARTS_ANEW = "MBINIT.REPAIRMB start req";
  localparam string WIDTH_SET   = "MBTRAIN.REPAIR Apply degrade resp";
  localparam string REPAIR_END  = "MBTRAIN.REPAIR end req";

  ucie_env_cfg cfg;
  train_log    log;

  // Direction of this die, and the one that the remote sends
  virtual link_if link_vif;
  virtual link_if remote_link_vif;

  // Lanes that the remote had reported before the die's last message. The
  // remote receives on these from then on
  local bit          named;
  local lane_map_e   remotes;
  local int unsigned judged;
  local int unsigned by_test;

  // Die has set its Lanes in the current repair
  local bit          width_set;
  local int unsigned ruled_out;
  local int unsigned ends_judged;

  `uvm_component_utils(lane_width_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void write(sb_packet t);
    string name = t.msg_name();
    if (!t.is_message()) return;
    if (name == STARTS_ANEW) named = 0;
    if (name inside {FIRST_NAMED, NAMED_AGAIN})
      check_map(lane_map_e'(t.msginfo()), name);
    if (name == NAMED_AGAIN && log.map_sent == LaneMapNoLanes) ruled_out++;
    if (name == WIDTH_SET) width_set = 1;
    if (name == "SBINIT done req") width_set = 0;
    if (name == REPAIR_END) check_end();
  endfunction

  // Repair ends after the answers of both dies, so each die has received the
  // Lanes of the other by then. If one die has no usable width left, both go to
  // TRAINERROR instead.
  local function void check_end();
    ends_judged++;
    if (!width_set)
      `uvm_error("repair_end_early", $sformatf(
        "expected %s of %s after its %s, it was sent before", REPAIR_END,
        log.get_name(), WIDTH_SET))
    if (log.map_sent == LaneMapNoLanes || log.map_received == LaneMapNoLanes)
      `uvm_error("repair_end_sent", $sformatf(
        "expected no %s after 000b, %s sent %b and its remote %b",
        REPAIR_END, log.get_name(), log.map_sent, log.map_received))
    width_set = 0;
  endfunction

  // Once the remote receives on only some of the Lanes, the others fail in this
  // die as well. After it has reported its own Lanes the die may therefore
  // report the remote's, in the same repair or in a later one, but no Lanes
  // that the remote never reported.
  local function void check_map(lane_map_e sent, string name);
    lane_map_e whole     = log.narrow ? LaneMapLanes0To7 : LaneMapAllLanes;
    lane_map_e local_map = widest_map(link_vif.opened, log.narrow);
    lane_map_e last_map  = local_map;
    if (link_vif.width_by_test || remote_link_vif.width_by_test) begin
      by_test++;
      return;
    end
    if (local_map == whole) last_map = widest_map(remote_link_vif.opened, log.narrow);

    // Die that software restricts to 8 Lanes reports one half, and its remote
    // may follow. All wires work in this case.
    if (cfg.target_x8[log.die_index]) local_map = LaneMapLanes0To7;
    if (local_map == whole && cfg.target_x8[1 - log.die_index]) last_map = LaneMapLanes0To7;
    judged++;
    if (!is_right(sent, local_map) &&
        !(named && last_map == remotes && is_right(sent, last_map)))
      `uvm_error("width_named", $sformatf(
        "expected Lanes %b in %s, as the test opened 0x%0h and 0x%0h, actual %b", local_map,
        name, link_vif.opened, remote_link_vif.opened, sent))
    named   = 1;
    remotes = last_map;
  endfunction

  // Link of 8 Lanes has two valid codes for all of them
  local function bit is_right(lane_map_e sent, lane_map_e wanted);
    if (log.narrow && wanted == LaneMapLanes0To7)
      return sent inside {LaneMapLanes0To7, LaneMapAllLanes};
    return sent == wanted;
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("lane_width_messages_checked", $sformatf(
      {"%0d messages about the Lanes checked, %0d left to the test's own ",
       "check, %0d repairs excluded by this die and %0d ends checked"},
      judged, by_test, ruled_out, ends_judged), UVM_LOW)
  endfunction
endclass
