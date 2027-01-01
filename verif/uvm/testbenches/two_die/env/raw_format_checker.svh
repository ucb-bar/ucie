// Checks that a die advertises the Raw Format to its remote exactly if software
// has enabled it. The reference is software's write and not the register, so a
// lost write is also detected.
class raw_format_checker extends uvm_subscriber #(sb_packet);
  localparam string OFFER   = "AdvCap.Adapter";
  localparam int    RAW_BIT = 0;

  // Log of this die, with the settings that its software requested
  train_log log;

  local int unsigned offers;
  local int unsigned changed;

  `uvm_component_utils(raw_format_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Stall form only makes the remote wait and contains no capabilities
  function void write(sb_packet t);
    if (t.msg_name() != OFFER || t.msginfo() == sb_packet::STALL_INFO) return;

    // Testbench has changed the message
    if (log.offer_changed) begin
      changed++;
      return;
    end
    log.last_offer = t.data;
    offers++;
    if (t.data[RAW_BIT] !== log.wants_raw_format)
      `uvm_error("raw_format_negotiated", $sformatf(
        "expected %s with Raw Format %b, as software set it, actual %b", OFFER,
        log.wants_raw_format, t.data[RAW_BIT]))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("raw_format_negotiated", $sformatf(
      "%0d offers of the Raw Format checked, %0d more changed by the testbench",
      offers, changed), UVM_LOW)
  endfunction
endclass
