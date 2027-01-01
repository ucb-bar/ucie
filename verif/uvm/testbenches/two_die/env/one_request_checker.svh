// Checks that a die has at most one Link Management request pending at a time
// on RDI, and one for its Adapters. A request is pending from its last bit to
// the last bit of the answer. A Stall is neither a request nor an answer.
//
// Request for LinkError can overtake another one, as LinkError has priority
// over every state. The rule doesn't mention this exception, so these cases are
// counted.
class one_request_checker extends uvm_component;
  localparam int LEVELS   = 2;
  localparam int ADAPTERS = 1;

  // Codes of the requests and their answers, for RDI and for the Adapters
  localparam logic [7:0] REQUEST_CODES [LEVELS] = '{8'h01, 8'h03};
  localparam logic [7:0] ANSWER_CODES  [LEVELS] = '{8'h02, 8'h04};
  localparam logic [7:0] LINK_ERROR             = 8'h0a;
  localparam logic [7:0] ACTIVE                 = 8'h01;
  localparam logic [7:0] PMNAK                  = 8'h02;
  localparam logic [7:0] PM_KINDS      []       = '{8'h04, 8'h08};

  // First request of a training, when nothing is pending from the old link
  localparam string      TRAINING   = "SBINIT done req";

  uvm_analysis_imp_packet_out #(sb_packet, one_request_checker)
    packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, one_request_checker)
    packet_in_export;

  local bit          open      [LEVELS];
  local logic [7:0]  kind      [LEVELS];
  local string       name_of   [LEVELS];
  local realtime     opened_at [LEVELS];
  local int unsigned requests;
  local int unsigned overtaken;

  `uvm_component_utils(one_request_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  function bit is_open(int level);
    return open[level];
  endfunction

  function void write_packet_out(sb_packet packet);
    if (!packet.is_message()) return;
    if (packet.msg_name() == TRAINING) open = '{default: 0};

    // Codes have another meaning in messages with data
    if (packet.has_data()) return;

    // Only the request for Active has a Stall form
    if (packet.msgsubcode() == ACTIVE &&
        packet.msginfo() == sb_packet::STALL_INFO) return;
    foreach (REQUEST_CODES[i])
      if (packet.msgcode() == REQUEST_CODES[i]) ask(i, packet);
  endfunction

  local function void ask(int level, sb_packet packet);
    if (open[level] && packet.msgsubcode() == LINK_ERROR) overtaken++;
    else if (open[level])
      `uvm_error("one_request", $sformatf(
        {"expected the answer to %s from %0.3f us before the next request, ",
         "actual %s"}, name_of[level], opened_at[level] / 1us, packet.msg_name()))
    requests++;
    open[level]      = 1;
    kind[level]      = packet.msgsubcode();
    name_of[level]   = packet.msg_name();
    opened_at[level] = $realtime;
  endfunction

  function void write_packet_in(sb_packet packet);
    if (!packet.is_message() || packet.has_data()) return;
    if (packet.msginfo() == sb_packet::STALL_INFO) return;
    foreach (ANSWER_CODES[i])
      if (packet.msgcode() == ANSWER_CODES[i] &&
          (packet.msgsubcode() == kind[i] ||
           packet.msgsubcode() == PMNAK && kind[i] inside {PM_KINDS}))
        open[i] = 0;
  endfunction

  function void report_phase(uvm_phase phase);
    if (requests > 0)
      `uvm_info("one_request", $sformatf(
        "%0d requests, one at a time, but for %0d overtaken by LinkError",
        requests, overtaken), UVM_LOW)
  endfunction
endclass
