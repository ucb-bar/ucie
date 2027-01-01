// Finds how much of the message that has to follow a new RDI state is visible
// on the design's sideband wires when a Domain Reset interrupts it
class cut_message_judge extends uvm_component;
  typedef enum int {CutMessageAlreadyReported, CutMessageStarted, CutMessagePrecedingPending,
      CutMessageNotStarted} cut_message_finding_e;

  localparam realtime UI = 1.25ns;
  localparam int unsigned WORD_BITS = 64;

  // Bits of one word are 1 UI apart
  localparam realtime LONGEST_STROBE_PERIOD = 1.5 * UI;

  // The monitor reports a message at the fall of the last strobe
  localparam realtime SEEN_BEFORE_END = 0.5 * UI;

  virtual sideband_serial_if sideband_serial_vif;

  // Wrapper of an injected fault delays the design's messages, so the wires
  // are not conclusive at the reset
  bit is_delayed;

  int unsigned findings[cut_message_finding_e];

  local bit [WORD_BITS-1:0] word;
  local int unsigned bits;
  local bit is_in_data;
  local realtime begun_at;

  `uvm_component_utils(cut_message_judge)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual sideband_serial_if)::get(
            this, "", "to_remote_vif", sideband_serial_vif))
      `uvm_fatal("missing_interface", "no sideband_serial_if named to_remote_vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    realtime last_rise;
    bit is_high;
    forever begin
      @(sideband_serial_vif.strobe);
      if (sideband_serial_vif.strobe === 1) begin
        if (bits != 0 && $realtime - last_rise > LONGEST_STROBE_PERIOD)
          forget();
        if (bits == 0 && !is_in_data) begun_at = $realtime;
        last_rise = $realtime;
        is_high = 1;
      end else if (is_high) begin
        is_high = 0;
        take_bit(sideband_serial_vif.data);
      end
    end
  endtask

  function void forget();
    bits = 0;
    is_in_data = 0;
  endfunction

  local function void take_bit(bit value);
    word[bits] = value;
    bits++;
    if (bits < WORD_BITS) return;
    bits = 0;
    is_in_data = !is_in_data && word != CLOCK_PATTERN &&
                 carries_data(word[4:0]);
  endfunction

  // State changed at `changed_at`, and the event that requires the message
  // occurred at `request_time`. A message that started before that event can't
  // be the expected one, but the expected one may be queued after it
  function cut_message_finding_e judge(sideband_msg_e message, realtime request_time,
                           realtime changed_at);
    cut_message_finding_e finding;
    if (is_delayed) finding = CutMessagePrecedingPending;
    else if (bits == 0 && !is_in_data ||
             begun_at > changed_at + SEEN_BEFORE_END) finding = CutMessageNotStarted;
    else if (begun_at < request_time) finding = CutMessagePrecedingPending;
    else finding = begins_with(message) ? CutMessageStarted : CutMessageNotStarted;
    note(finding, $sformatf("%s, %0d bits out", message.name(), bits));
    return finding;
  endfunction

  function void note(cut_message_finding_e finding, string text);
    findings[finding]++;
    `uvm_info("truncated_message", {finding.name(), ", ", text}, UVM_LOW)
  endfunction

  local function bit begins_with(sideband_msg_e message);
    sideband_packet whole = make_packet(message);
    bit [WORD_BITS-1:0] differences = word ^ whole.pack_header();
    if (is_in_data) return 0;
    for (int unsigned i = 0; i < bits; i++) if (differences[i]) return 0;
    return 1;
  endfunction

  function sideband_packet make_packet(sideband_msg_e message);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.location = SidebandLocationLink;
    packet.direction = SidebandDirectionToRemote;
    packet.set_message(message);
    packet.start_time = begun_at;
    return packet;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (findings.size() == 0) return;
    `uvm_info("truncated_messages", $sformatf(
        "%0d reported before, %0d begun, %0d after another, %0d not begun",
        findings[CutMessageAlreadyReported], findings[CutMessageStarted],
            findings[CutMessagePrecedingPending],
        findings[CutMessageNotStarted]), UVM_LOW)
  endfunction
endclass
