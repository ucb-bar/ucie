// Coverage of the register accesses by requester, link state and kind of
// mistake, and of the messages that overtook a slow access
class register_access_coverage extends uvm_component
    implements adapter_watcher;
  adapter_link_state link;
  uvm_analysis_imp_local #(sideband_packet, register_access_coverage) local_imp;

  `uvm_component_utils(register_access_coverage)

  // Requests of the Protocol Layer without a completion
  local int unsigned waiting;

  // Number of these as the last request of the remote arrived
  local int unsigned waiting_at_request;

  covergroup protocol_accesses with function sample(logic [3:0] status,
                                                    sideband_opcode_e opcode);
    option.per_instance = 1;
    option.comment = "registers of this die over FDI in any state";
    states: coverpoint status {
      bins each[] = {StatusReset, StatusActive, StatusActivePmnak,
                     StatusRetrain, StatusLinkReset, StatusDisabled,
                     StatusLinkError};
    }
    reads: coverpoint is_register_read(opcode);
    both: cross states, reads;
  endgroup

  covergroup broken_requests with function sample(request_flaw_e flaw,
                                                  sideband_location_e side);
    option.per_instance = 1;
    option.comment = "reserved and unaligned fields";
    flaws: coverpoint flaw;
    sides: coverpoint side {bins buses[] = {SidebandLocationRdi, SidebandLocationFdi};}
    both: cross flaws, sides;
  endgroup

  covergroup passed_accesses with function sample(sideband_msg_e answer,
                                                  int unsigned waiting);
    option.per_instance = 1;
    option.comment = "answers to the remote while accesses on FDI wait";
    answers: coverpoint answer {
      bins each[] = {SidebandMsgLinkMgmtAdapter0RspActive,
                     SidebandMsgLinkMgmtAdapter0RspLinkReset,
                     SidebandMsgLinkMgmtAdapter0RspPmnak, SidebandMsgParityFeatureNak};
    }
    behind_it: coverpoint waiting {
      bins one = {1};
      bins more = {[2:$]};
    }
    both: cross answers, behind_it;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    local_imp = new("local_imp", this);
    protocol_accesses = new();
    broken_requests = new();
    passed_accesses = new();
  endfunction

  virtual function void restart();
    waiting = 0;
    waiting_at_request = 0;
  endfunction

  virtual function void write_local(sideband_packet packet);
    if (packet.direction == SidebandDirectionToRemote && is_register_request(packet.opcode))
    begin
      protocol_accesses.sample(link.fdi, packet.opcode);
      note_flaw(packet);
      waiting++;
    end else if (is_completion(packet.opcode) && waiting != 0) waiting--;
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (packet.direction == SidebandDirectionFromRemote) begin
      if (is_register_request(packet.opcode)) note_flaw(packet);
      else waiting_at_request = waiting;
    end else if (waiting != 0 && waiting_at_request != 0)
      passed_accesses.sample(packet.message, waiting);
  endfunction

  local function void note_flaw(sideband_packet packet);
    request_flaw_e flaw;
    if (packet.find_flaw(flaw)) broken_requests.sample(flaw, packet.location);
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
  endfunction

  virtual function void note_rdi_event(layer_event item);
  endfunction

  virtual function void note_fdi_event(layer_event item);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
  endfunction

  virtual function void note_rdi_word(layer_flit word);
  endfunction

  virtual function void note_fdi_word(layer_flit word);
  endfunction
endclass
