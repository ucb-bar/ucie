// Compares the packets that one agent sent with those that the monitor of the
// other agent received
class sideband_selftest_scoreboard extends uvm_component;
  uvm_tlm_analysis_fifo #(sideband_packet) sent_fifo;
  uvm_tlm_analysis_fifo #(sideband_packet) seen_fifo;

  local int unsigned packets_matched;

  `uvm_component_utils(sideband_selftest_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_fifo = new("sent_fifo", this);
    seen_fifo = new("seen_fifo", this);
  endfunction

  virtual task run_phase(uvm_phase phase);
    sideband_packet sent, seen;
    forever begin
      seen_fifo.get(seen);
      if (!take_sent(sent)) begin
        `uvm_error("loop", {"expected nothing, actual ", seen.convert2string()})
        continue;
      end
      if (sent.is_clock_pattern != seen.is_clock_pattern ||
          (!sent.is_clock_pattern &&
           (sent.pack_header() != seen.header_seen ||
            sent.pack_data() != seen.data_seen)))
        `uvm_error("loop", {"expected ", sent.convert2string(), ", actual ",
                            seen.convert2string()})
      else packets_matched++;
    end
  endtask

  // Header without its data never counts as a received packet
  local function bit take_sent(output sideband_packet sent);
    do if (!sent_fifo.try_get(sent)) return 0;
    while (sent.error == SidebandErrorMissingData);
    return 1;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (packets_matched == 0)
      `uvm_error("loop", "expected traffic, actual none")
    if (sent_fifo.used() > 1)
      `uvm_error("loop", $sformatf("expected all packets seen, actual %0d lost",
                                   sent_fifo.used()))
  endfunction
endclass
