// Compares the items that one driver sent with those that the monitor received.
// Flits keep their order, and packets may overtake each other when one waits
// for a credit
class layer_selftest_scoreboard extends uvm_component;
  uvm_tlm_analysis_fifo #(layer_seq_item) sent_fifo;
  uvm_tlm_analysis_fifo #(layer_flit) flit_fifo;
  uvm_tlm_analysis_fifo #(sideband_packet) packet_fifo;
  uvm_analysis_imp #(layer_event, layer_selftest_scoreboard) event_imp;

  layer_direction_e direction;

  local layer_seq_item expected_flits[$];
  local layer_seq_item expected_packets[$];
  local int unsigned flits_matched;
  local int unsigned packets_matched;

  // Received Flit that hasn't been sent so far
  local bit has_unsent_flit;

  // Matches before the last reset. A scoreboard without a match after it fails
  local int unsigned matched_before;
  local bit was_reset;

  `uvm_component_utils(layer_selftest_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_fifo = new("sent_fifo", this);
    flit_fifo = new("flit_fifo", this);
    packet_fifo = new("packet_fifo", this);
    event_imp = new("event_imp", this);
  endfunction

  // Items in flight at the start of a reset are lost
  virtual function void write(layer_event item);
    if (item.kind != LayerEventResetStarted) return;
    was_reset = 1;
    matched_before = flits_matched + packets_matched;
    expected_flits.delete();
    expected_packets.delete();
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      collect_sent();
      check_flits();
      check_packets();
    join
  endtask

  local task collect_sent();
    layer_seq_item item;
    forever begin
      sent_fifo.get(item);
      if (item.operation == LayerOperationSendData) expected_flits.push_back(item);
      else expected_packets.push_back(item);
    end
  endtask

  // Driver counts neither a corrupted word nor one that a LinkError
  // interrupted
  local function bit is_lost(layer_flit flit);
    return flit.has_error || flit.status == StatusLinkError;
  endfunction

  local task check_flits();
    layer_flit flit;
    layer_seq_item expected;
    forever begin
      flit_fifo.get(flit);
      if (flit.direction != direction || is_lost(flit)) continue;
      has_unsent_flit = 1;
      wait (expected_flits.size() != 0);
      has_unsent_flit = 0;
      expected = expected_flits.pop_front();
      if (flit.data != expected.data)
        `uvm_error("loop", $sformatf("expected Flit %p, actual %p",
                                     expected.data, flit.data))
      else flits_matched++;
    end
  endtask

  local task check_packets();
    sideband_packet packet;
    forever begin
      packet_fifo.get(packet);
      if (packet.direction != (direction == LayerDirectionDownward
                               ? SidebandDirectionToRemote : SidebandDirectionFromRemote))
        continue;
      if (!remove_expected(packet))
        `uvm_error("loop", {"expected no such packet, actual ",
                            packet.convert2string()})
      else packets_matched++;
    end
  endtask

  local function bit remove_expected(sideband_packet packet);
    foreach (expected_packets[i])
      if (!expected_packets[i].was_aborted &&
          expected_packets[i].packet.pack_header() == packet.header_seen &&
          expected_packets[i].packet.pack_data() == packet.data_seen) begin
        expected_packets.delete(i);
        return 1;
      end
    return 0;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("loop", $sformatf("%s matched %0d Flits and %0d packets",
                                direction.name(), flits_matched,
                                packets_matched), UVM_LOW)
    if (flits_matched == 0 || packets_matched == 0)
      `uvm_error("loop", "expected Flits and packets, actual none of one kind")
    if (was_reset && flits_matched + packets_matched == matched_before)
      `uvm_error("loop", "expected traffic after the last reset, actual none")
    if (has_unsent_flit)
      `uvm_error("loop", $sformatf("expected no Flit, actual %0d never sent",
                                   flit_fifo.used() + 1))
    if (expected_flits.size() > 1)
      `uvm_error("loop", $sformatf("expected all Flits seen, actual %0d lost",
                                   expected_flits.size()))

    // Packet may still wait for a credit
    foreach (expected_packets[i])
      if (expected_packets[i].is_finished() && !expected_packets[i].was_aborted)
        `uvm_error("loop", {"expected to see a packet, actual lost ",
                            expected_packets[i].packet.convert2string()})
  endfunction
endclass
