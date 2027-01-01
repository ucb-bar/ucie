// Domain Reset truncates the packet that the design was sending, which the
// shared monitor can't detect. This class counts what a reset may leave on the
// wires
class sideband_cut_watch extends uvm_subscriber #(sideband_packet);
  // Truncated words that the monitor hasn't reported yet
  int unsigned cuts[sideband_direction_e];

  // Requests of the remote to end the training without a response so far
  int unsigned end_requests;

  // Used by a test that waits for a message
  sideband_packet last;
  realtime last_end;
  event has_message;

  `uvm_component_utils(sideband_cut_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cuts[SidebandDirectionToRemote] = 0;
    cuts[SidebandDirectionFromRemote] = 0;
  endfunction

  virtual function void write(sideband_packet t);
    if (!t.is_clock_pattern) begin
      last = t;
      last_end = $realtime;
      -> has_message;
    end
    if (t.message == SidebandMsgTrainErrorEntryReq && t.direction == SidebandDirectionFromRemote &&
        counts_for_design(t)) end_requests++;
    if (t.message == SidebandMsgTrainErrorEntryResp && t.direction == SidebandDirectionToRemote &&
        end_requests > 0) end_requests--;
  endfunction
endclass

class cut_message_catcher extends uvm_report_catcher;
  sideband_cut_watch watch;
  int unsigned reports_excused;

  `uvm_object_utils(cut_message_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    if (get_severity() != UVM_ERROR || !is_left_by_reset()) return THROW;
    reports_excused++;
    set_severity(UVM_INFO);
    set_id("EXCUSED");
    return THROW;
  endfunction

  // Design's own clock pattern makes the shared checker discard an earlier
  // request, to which the design still has to respond
  local function bit is_left_by_reset();
    if (get_id() == "sideband_link_response_has_request")
      return watch.end_requests > 0 &&
             uvm_is_match("SidebandDirectionToRemote*TRAINERROR Entry resp*", get_message());
    if (get_id() != "sideband_link_word_length") return 0;
    return is_cut(SidebandDirectionToRemote) || is_cut(SidebandDirectionFromRemote);
  endfunction

  local function bit is_cut(sideband_direction_e direction);
    if (watch.cuts[direction] == 0 ||
        !uvm_is_match({direction.name(), "*"}, get_message())) return 0;
    watch.cuts[direction]--;
    return 1;
  endfunction
endclass
