// Checks the answer to the remote's parameters. The answer contains the highest
// rate that both dies support, repeats the remote's request for a running
// clock, and grants the two optional features only if both dies can use them.
// The local request may contain the second clock phase only together with a
// rate that needs it.
class param_checker extends uvm_component;
  localparam string OPENING = "SBINIT done req";
  localparam string REQUEST = "MBINIT.PARAM configuration req";
  localparam string ANSWER  = "MBINIT.PARAM configuration resp";

  localparam int CLOCK_RUNS  = 9;
  localparam int CLOCK_PHASE = 10;
  localparam int EXTENSIONS  = 14;
  localparam int TX_ADJUST   = 15;

  uvm_analysis_imp_packet_out #(sb_packet, param_checker) packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, param_checker)  packet_in_export;

  // Parameters of the current training, in either order of arrival
  local bit [63:0]   ours;
  local bit [63:0]   theirs;
  local bit [63:0]   answer;
  local bit          seen [string];
  local int unsigned checked;
  local int unsigned slower;

  `uvm_component_utils(param_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  function void write_packet_out(sb_packet packet);
    case (packet.msg_name())
      OPENING: seen.delete();
      REQUEST: begin
        ours = packet.data;
        if (ours[CLOCK_PHASE] && ours[3:0] < Rate24)
          `uvm_error("param_request", $sformatf(
            "expected no clock phase requested below 24 GT/s, actual 0x%0h", ours))
        seen["ours"] = 1;
        judge();
      end
      ANSWER: begin
        answer = packet.data;
        if (!seen.exists("theirs"))
          `uvm_error("param_answer_early",
            "expected no answer before a request")
        seen["answer"] = 1;
        judge();
      end
      default: ;
    endcase
  endfunction

  function void write_packet_in(sb_packet packet);
    if (packet.msg_name() != REQUEST) return;
    theirs = packet.data;
    seen["theirs"] = 1;
  endfunction

  local function void judge();
    bit [3:0] rate = ours[3:0] < theirs[3:0] ? ours[3:0] : theirs[3:0];
    if (seen.num() != 3) return;
    checked++;
    slower += ours[3:0] != theirs[3:0];
    check_field("the highest common rate", rate, answer[3:0]);
    check_field("the remote's clock mode", theirs[CLOCK_RUNS],
                answer[CLOCK_RUNS]);
    check_field("the clock phase", theirs[CLOCK_PHASE] &&
                rate inside {4'(Rate24), 4'(Rate32)}, answer[CLOCK_PHASE]);
    if (!(ours[EXTENSIONS] && theirs[EXTENSIONS]))
      check_field("sideband extensions", 0, answer[EXTENSIONS]);
    check_field("the Tx adjustment", ours[TX_ADJUST] && theirs[TX_ADJUST],
                answer[TX_ADJUST]);

    // Without this a second answer in the same training would be judged again
    seen.delete("answer");
  endfunction

  local function void check_field(string field_name, bit [3:0] wanted, bit [3:0] actual_value);
    if (actual_value !== wanted)
      `uvm_error("param_answer_value", $sformatf(
        "expected 0x%0h for %s in the answer 0x%0h to 0x%0h with 0x%0h of our own, actual 0x%0h",
        wanted, field_name, answer, theirs, ours, actual_value))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("param_answers_checked", $sformatf(
      "%0d answers to the remote's parameters checked, %0d at unlike rates",
      checked, slower), UVM_LOW)
  endfunction
endclass
