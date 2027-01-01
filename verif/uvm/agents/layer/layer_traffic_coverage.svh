// Covers Flits, configuration packets and error reports
class layer_traffic_coverage extends uvm_component;
  uvm_analysis_imp_flit #(layer_flit, layer_traffic_coverage) flit_imp;
  uvm_analysis_imp_packet #(sideband_packet, layer_traffic_coverage) packet_imp;
  uvm_analysis_imp_event #(layer_event, layer_traffic_coverage) event_imp;

  `uvm_component_utils(layer_traffic_coverage)

  local layer_direction_e direction;
  local bit follows_quickly;
  local time last_flit[layer_direction_e];
  local sideband_packet packet;
  local layer_pins_s pins;

  // Two Flits within this time were at most separated by short waits
  localparam time QUICK_TIME = 5ns;

  covergroup flits;
    option.per_instance = 1;
    option.comment = "data transfer";
    direction: coverpoint direction;
    back_to_back: coverpoint follows_quickly;
    pace_by_direction: cross direction, back_to_back;
  endgroup

  covergroup config_packets;
    option.per_instance = 1;
    option.comment = "packets on the configuration bus";
    sender: coverpoint packet.direction;
    kind: coverpoint packet.opcode {
      bins request_without_data = {SidebandOpcodeMemoryRead32, SidebandOpcodeConfigurationRead32,
                                   SidebandOpcodeMemoryRead64, SidebandOpcodeConfigurationRead64};
      bins request_with_data = {SidebandOpcodeMemoryWrite32, SidebandOpcodeConfigurationWrite32,
                                SidebandOpcodeMemoryWrite64, SidebandOpcodeConfigurationWrite64};
      bins completion = {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                         SidebandOpcodeCompletionWith64Data};
      bins message_without_data = {SidebandOpcodeMessageWithoutData};
      bins message_with_data = {SidebandOpcodeMessageWithData};
    }
    kind_by_sender: cross sender, kind;
  endgroup

  covergroup error_reports;
    option.per_instance = 1;
    option.comment = "the four error signals of the Lower Layer";
    framing: coverpoint pins.pl_error { bins seen = {1}; }
    correctable: coverpoint pins.pl_cerror { bins seen = {1}; }
    nonfatal: coverpoint pins.pl_nferror { bins seen = {1}; }
    training: coverpoint pins.pl_trainerror { bins seen = {1}; }
    lost_data: coverpoint pins.pl_error && pins.pl_valid {
      bins seen = {1};
    }
    is_gated: coverpoint permits_clock_gating(pins.pl_state_sts);
  endgroup

  // FDI only permits some of these kinds of packets
  covergroup fdi_packets;
    option.per_instance = 1;
    option.comment = "register accesses on FDI";
    request: coverpoint packet.opcode iff (packet.direction == SidebandDirectionToRemote) {
      bins kinds[] = {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                      SidebandOpcodeConfigurationRead32,
                      SidebandOpcodeConfigurationWrite32, SidebandOpcodeMemoryRead64,
                      SidebandOpcodeMemoryWrite64,
                      SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite64};
    }
    destination: coverpoint packet.destination
        iff (packet.direction == SidebandDirectionToRemote) {
      bins layers[] = {SidebandLayerAdapter, SidebandLayerPhy};
    }
    completion: coverpoint packet.opcode iff (packet.direction == SidebandDirectionFromRemote) {
      bins kinds[] = {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                      SidebandOpcodeCompletionWith64Data};
    }
  endgroup

  function new(string name, uvm_component parent);
    layer_config cfg;
    super.new(name, parent);
    flit_imp = new("flit_imp", this);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
    flits = new();
    if (uvm_config_db #(layer_config)::get(parent, "", "cfg", cfg) &&
        cfg.config_location == SidebandLocationFdi) fdi_packets = new();
    else config_packets = new();
    error_reports = new();
  endfunction

  virtual function void write_flit(layer_flit flit);
    if (flit.has_error) return;
    direction = flit.direction;
    follows_quickly = last_flit.exists(direction) &&
                      $time - last_flit[direction] < QUICK_TIME;
    last_flit[direction] = $time;
    flits.sample();
  endfunction

  virtual function void write_packet(sideband_packet packet);
    this.packet = packet;
    if (config_packets != null) config_packets.sample();
    if (fdi_packets != null) fdi_packets.sample();
  endfunction

  virtual function void write_event(layer_event item);
    if (item.kind != LayerEventErrorReported) return;
    pins = item.now;
    error_reports.sample();
  endfunction
endclass
