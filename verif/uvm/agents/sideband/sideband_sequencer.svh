// Provides the packets on the link to sequences and manages the tags, credits
// and requests that the sequences share
class sideband_sequencer extends uvm_sequencer #(sideband_packet);
  sideband_config cfg;
  uvm_analysis_imp #(sideband_packet, sideband_sequencer) packet_imp;

  // Incremented for each new link, which ends all open exchanges
  int unsigned link_session;

  local mailbox #(sideband_packet) listeners[$];
  local int unsigned credits;

  // Credits of the design that wait for a packet to return in
  local int unsigned owed_credits;
  local int unsigned credits_in_requests;
  local bit [31:0] tags_in_use;

  // Indexed by message code, as each code permits one open request
  local bit request_open[256];
  local sideband_msg_e open_request[256];

  // Response from before that belongs to an older request with the same code
  local bit request_was_sent[256];

  `uvm_component_utils(sideband_sequencer)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    release_all();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (cfg.request_returns_credit)
      `uvm_info("credits", $sformatf("%0d returned in requests",
                                     credits_in_requests), UVM_LOW)
  endfunction

  // Returns a mailbox that receives all packets of both directions
  function mailbox #(sideband_packet) listen();
    mailbox #(sideband_packet) listener = new();
    listeners.push_back(listener);
    return listener;
  endfunction

  function void stop_listening(mailbox #(sideband_packet) listener);
    foreach (listeners[i])
      if (listeners[i] == listener) begin
        listeners.delete(i);
        return;
      end
  endfunction

  virtual function void write(sideband_packet packet);
    track(packet);
    foreach (listeners[i]) void'(listeners[i].try_put(packet));
  endfunction

  local function void track(sideband_packet packet);
    sideband_message_table messages = sideband_message_table::get();
    if (packet.is_clock_pattern) release_all();
    if (packet.message == SidebandMsgLinkMgmtRdiReqLinkError) abandon_link_requests();
    if (packet.direction == SidebandDirectionFromRemote) begin
      if (messages.is_link_management_request(packet.message) &&
          open_request[packet.message_code] == packet.message)
        request_was_sent[packet.message_code] = 1;
      return;
    end
    if (is_completion(packet.opcode) && !packet.is_stall())
      tags_in_use[packet.tag] = 0;
    if (!is_message(packet.opcode) && packet.credit_return) credits++;
    if (packet.message == SidebandMsgNopCrd) credits += packet.message_info;
    if (messages.is_link_management_response(packet.message) &&
        !packet.is_stall()) begin
      // Code of a response is one higher than the code of its request
      bit [7:0] code = packet.message_code - 1;
      if (messages.answers(packet.message, open_request[code]) &&
          request_was_sent[code])
        release_link_request(open_request[code]);
    end
  endfunction

  function void release_all();
    link_session++;
    credits = cfg.register_credits;
    owed_credits = 0;
    tags_in_use = 0;
    foreach (request_open[code])
      if (!cfg.survives_link_loss(open_request[code])) request_open[code] = 0;
  endfunction

  // All waiting sequences resume at the same time, and the first one may take
  // the last credit
  task reserve_access(output bit [4:0] tag);
    while (credits == 0 && cfg.has_link_credits || &tags_in_use)
      wait ((credits > 0 || !cfg.has_link_credits) && !(&tags_in_use));
    if (cfg.has_link_credits) credits--;
    do tag = $urandom(); while (tags_in_use[tag]);
    tags_in_use[tag] = 1;
  endtask

  function void owe_credit();
    owed_credits++;
  endfunction

  // For the next request, which returns one of these credits
  function bit put_credit_in_request();
    bit has_credit = take_owed_credit();
    credits_in_requests += has_credit;
    return has_credit;
  endfunction

  // Whether a packet that leaves now has to return one of these credits
  function bit take_owed_credit();
    if (owed_credits == 0) return 0;
    owed_credits--;
    return 1;
  endfunction

  task reserve_link_request(sideband_msg_e message);
    bit [7:0] code = sideband_message_table::get().describe(message).code;
    while (request_open[code]) wait (!request_open[code]);
    request_open[code] = 1;
    request_was_sent[code] = 0;
    open_request[code] = message;
  endtask

  // Whether the design still has to respond to this request
  function bit has_open_link_request(sideband_msg_e message);
    bit [7:0] code = sideband_message_table::get().describe(message).code;
    return request_open[code] && open_request[code] == message;
  endfunction

  function void release_link_request(sideband_msg_e message);
    request_open[sideband_message_table::get().describe(message).code] = 0;
  endfunction

  // LinkError ends every handshake except its own
  local function void abandon_link_requests();
    foreach (open_request[code])
      if (open_request[code] != SidebandMsgLinkMgmtRdiReqLinkError &&
          !cfg.survives_link_loss(open_request[code]))
        request_open[code] = 0;
  endfunction
endclass
