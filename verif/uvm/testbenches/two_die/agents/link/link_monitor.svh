// Splits the wire measurements at every training message that starts or ends a
// step. Reports each period with a parked clock and each change of the driven
// Lanes
class link_monitor extends uvm_monitor;
  // Message codes of the requests in MBINIT, MBTRAIN and PHYRETRAIN, followed
  // by those that start and end a test
  localparam logic [7:0] STEP_REQUESTS [3] = '{8'hA5, 8'hB5, 8'hC5};
  localparam logic [7:0] TEST_REQUEST      = 8'h85;

  // First message of every training, sent before any forwarded clock
  localparam logic [7:0] OUT_OF_RESET      = 8'h91;

  // Sent once the die runs at its new rate, with the clock still off
  localparam string      NEW_RATE          = "MBTRAIN.SPEEDIDLE done req";

  link_agent_cfg                              cfg;
  uvm_analysis_port #(link_window)            window_ap;
  uvm_analysis_port #(clk_gap_item)           gap_ap;
  uvm_analysis_port #(lane_drive_item)        drive_ap;
  uvm_analysis_imp #(sb_packet, link_monitor) packet_export;

  // Training step of the last message, and the activity of the wires in it.
  // Test messages don't name their step.
  local string step       = "RESET";
  local string label      = "RESET";
  local string label_step = "RESET";

  `uvm_component_utils(link_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    window_ap     = new("window_ap", this);
    gap_ap        = new("gap_ap", this);
    drive_ap      = new("drive_ap", this);
    packet_export = new("packet_export", this);
  endfunction

  task run_phase(uvm_phase phase);
    fork
      collect_gaps();
      collect_drives();
    join
  endtask

  local task collect_drives();
    lane_drive_item item;
    forever begin
      wait (cfg.link_vif.drives.size() > 0);
      item = lane_drive_item::type_id::create("item");
      item.drive = cfg.link_vif.drives.pop_front();
      `uvm_info("lane_drive", item.convert2string(), UVM_HIGH)
      drive_ap.write(item);
    end
  endtask

  local task collect_gaps();
    clk_gap_item item;
    forever begin
      wait (cfg.link_vif.gaps.size() > 0);
      item = clk_gap_item::type_id::create("item");
      item.gap = cfg.link_vif.gaps.pop_front();
      `uvm_info("clk_gap", item.convert2string(), UVM_HIGH)
      gap_ap.write(item);
    end
  endtask

  // Test messages mark the start and end of each pattern, so every point of a
  // sweep gets a separate window. Answers follow immediately and would only
  // split it.
  function void write(sb_packet packet);
    string name = packet.msg_name();
    if (!packet.is_message()) return;
    if (packet.msgcode() == OUT_OF_RESET || name == NEW_RATE)
      cfg.link_vif.forget_ui();
    if (packet.msgcode() inside {OUT_OF_RESET, STEP_REQUESTS})
      step = first_word(name);
    else if (packet.msgcode() != TEST_REQUEST) return;
    close_window(packet.msgcode() == TEST_REQUEST ? {step, ", ", name} : name);
  endfunction

  local function string first_word(string packet_text);
    foreach (packet_text[i]) if (packet_text[i] == " ") return packet_text.substr(0, i - 1);
    return packet_text;
  endfunction

  function void close_window(string next_label);
    link_window window = link_window::type_id::create("window");
    window.label    = label;
    window.step     = label_step;
    window.levels   = cfg.link_vif.lanes;
    window.end_time = $realtime;
    window.stats    = cfg.link_vif.stats;
    cfg.link_vif.clear_stats();
    label      = next_label;
    label_step = is_exit(next_label) ? "" : step;
    if (window.stats.clk_edges > 0) window_ap.write(window);
  endfunction

  // Activity after these messages belongs to the next step, which may be
  // ACTIVE
  local function bit is_exit(string packet_text);
    return packet_text == {step, " end req"} || packet_text == {step, " done req"};
  endfunction
endclass
