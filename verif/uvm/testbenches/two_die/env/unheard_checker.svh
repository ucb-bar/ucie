`uvm_analysis_imp_decl(_pattern)

// Checks that the PHY accepts every message that a remote may send, in every
// state of this die. The PHY drops a message that no block accepts and only
// records it, and the handshake that the message belongs to can then hang.
//
// Pattern that opens a training isn't a message. If a die still waits in
// SBINIT when its remote restarts, it decodes the words of the pattern as
// messages until its wait times out. This has no effect, so these words are
// only counted.
class unheard_checker extends uvm_subscriber #(sb_packet);
  localparam logic [7:0] VENDOR_CODE = 8'hff;

  virtual phy_log_if phy_log_vif;
  train_log          log;

  // Answer to a request that a test sends in place of this die. The die has
  // sent no request and drops the answer correctly.
  string             unasked;

  uvm_analysis_imp_pattern #(sb_packet, unheard_checker) pattern_export;

  local string       last_message;
  local bit          is_vendor;
  local realtime     arrived;
  local realtime     pattern_arrived;
  local int unsigned pattern_words;
  local int unsigned unasked_answers;

  `uvm_component_utils(unheard_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    pattern_export = new("pattern_export", this);
  endfunction

  function void write(sb_packet t);
    if (!t.is_message()) return;
    last_message = t.msg_name();
    is_vendor    = t.msgcode() == VENDOR_CODE;
    arrived      = $realtime;
  endfunction

  function void write_pattern(sb_packet t);
    pattern_arrived = $realtime;
  endfunction

  // Record stays set until a reset. A second message is therefore only
  // visible by the drop itself, which is allowed while the die is down.
  task run_phase(uvm_phase phase);
    bit noted;
    forever begin
      @(posedge phy_log_vif.clock);
      if (phy_log_vif.reset !== 1'b0) noted = 0;
      else if (noted ? phy_log_vif.dropped === 1'b1 && !may_ignore() :
                       phy_log_vif.unheard === 1'b1) begin
        noted = 1;
        judge();
      end
    end
  endtask

  local function bit may_ignore();
    return is_vendor || log.state() inside {LtsmStateReset, LtsmStateTrainError};
  endfunction

  local function void judge();
    if (pattern_arrived > arrived) pattern_words++;
    else if (unasked != "" && last_message == unasked) unasked_answers++;
    else
      `uvm_error("sb_unheard", $sformatf(
        {"expected the PHY to take every message, it dropped one in %s. The ",
         "last to arrive was %s, %0.1f ns before"},
        log.state().name(), last_message, ($realtime - arrived) / 1ns))
  endfunction

  function void report_phase(uvm_phase phase);
    if (pattern_words > 0)
      `uvm_info("pattern_word_count", $sformatf(
        "%0d words of a new pattern taken for a message", pattern_words),
        UVM_LOW)
    if (unasked_answers > 0)
      `uvm_info("unrequested_answers", $sformatf(
        "%0d answers dropped that this die never requested", unasked_answers),
        UVM_LOW)
  endfunction
endclass
