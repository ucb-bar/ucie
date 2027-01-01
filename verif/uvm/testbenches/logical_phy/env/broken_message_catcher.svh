// Shared checkers check the remote too, and an intentionally broken message
// isn't a fault of the design. Each injected fault excuses one report of each
// kind, if the report names the broken message, the one inserted before it or a
// response to them
class broken_message_catcher extends uvm_report_catcher;
  message_spoiler spoiler;
  int unsigned reports_excused;

  // Set only by tests in which the remote violates the spec so that only the
  // end of the training is relevant
  bit excuses_all;

  // Reports of each kind since the last fault
  local bit is_excused[string];

  // 1 if the injected fault corrupts the opcode of the header
  bit spoils_opcodes;

  `uvm_object_utils(broken_message_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  function void start_fault();
    is_excused.delete();
  endfunction

  virtual function action_e catch();
    string id = get_id();
    if (excuses_all && spoiler.has_struck && get_severity() == UVM_ERROR &&
        id != "training_ends_in_time") begin
      reports_excused++;
      set_severity(UVM_INFO);
      set_id("EXCUSED");
      return THROW;
    end
    if (get_severity() != UVM_ERROR || !spoiler.has_struck ||
        is_excused.exists(id) || !is_about_fault(id, get_message()))
      return THROW;
    is_excused[id] = 1;
    reports_excused++;
    set_severity(UVM_INFO);
    set_id("EXCUSED");
    return THROW;
  endfunction

  local function bit is_about_fault(string id, string text);
    bit is_out_of_place = spoiler.fault == MessageFaultOutOfOrder;
    if (spoiler.fault == MessageFaultPowerLoss)
      return id == "sideband_link_word_length" && contains(text, "SidebandDirectionFromRemote");
    if (spoiler.fault == MessageFaultPacketInData) return id == "sideband_packet_control_parity";
    case (id)
      "sideband_packet_opcode_defined", "sideband_packet_opcode_supported":
        return spoils_opcodes;
      "sideband_packet_message_info_legal", "sideband_packet_message_data_legal",
      "sideband_packet_data_parity", "sideband_packet_control_parity",
      "sideband_packet_message_supported":
        return names(text, spoiler.struck_message) ||
               is_out_of_place && names(text, spoiler.injected_message);
      "sideband_link_response_has_request":
        return names(text, spoiler.struck_message) ||
               names_answer(text, spoiler.struck_message) ||
               is_out_of_place && (names(text, spoiler.injected_message) ||
                                   names_answer(text, spoiler.injected_message));
      default: return 0;
    endcase
  endfunction

  // Spec assigns one code to two messages, and the monitor can report only
  // one of them
  local function bit names(string text, sideband_msg_e message);
    sideband_message_table messages = sideband_message_table::get();
    sideband_message_s sent = messages.describe(message);
    sideband_message_s seen = messages.describe(
        messages.decode(sent.has_data, sent.code, sent.subcode));
    return contains(text, {"{", sent.name, "}"}) ||
           contains(text, {"{", seen.name, "}"});
  endfunction

  local function bit contains(string text, string part);
    for (int first = 0; first + part.len() <= text.len(); first++)
      if (text.substr(first, first + part.len() - 1) == part) return 1;
    return 0;
  endfunction

  local function bit names_answer(string text, sideband_msg_e message);
    sideband_message_table messages = sideband_message_table::get();
    return messages.is_training_request(message) &&
           names(text, messages.response_to(message));
  endfunction
endclass
