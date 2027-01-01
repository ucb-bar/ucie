// Checks how long one die sends the SBINIT Out of Reset message. The die has to
// repeat the message until it receives the same one from its remote, and then
// has to stop.
//
// Sent messages count at the die's own pins and received ones on the wires in
// front of its receiver, as a test can hold packets back between two dies. The
// first message always has to be sent, even if the remote's arrived earlier.
class out_of_reset_checker extends uvm_subscriber #(sb_packet);
  localparam string   MESSAGE  = "SBINIT out of Reset";
  localparam realtime BIT_TIME = 1250ps;

  // Message and the gap after it
  localparam int      ROUND_UI = 96;

  // Spec gives no time for the die to stop, so this limit is chosen by the
  // testbench, as for the pattern before. One message can be in transmission
  // while the die receives the other one.
  localparam int      REACTION = 1;

  // Maximum time from one message to the next, also chosen by the testbench. It
  // includes the wait for a busy sideband.
  localparam realtime PAUSE    = 2 * ROUND_UI * BIT_TIME;

  virtual link_if                                             link_vif;
  virtual phy_port_if                                         phy_port_vif;
  uvm_analysis_imp_pattern #(sb_packet, out_of_reset_checker) pattern_export;

  // Trainings in which the die received the message, and the number of cases
  // that weren't judged
  int unsigned heard_times;
  int unsigned most_behind;

  // Start of the last message of this training, and the number of messages that
  // began after the die had received the other one
  local realtime     last_sent;
  local int unsigned sent;
  local int unsigned behind;
  local realtime     heard;

  // Die has continued with another message
  local bit          went_on;

  `uvm_component_utils(out_of_reset_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    pattern_export = new("pattern_export", this);
  endfunction

  task run_phase(uvm_phase phase);
    fork
      follow_pins();
      forever begin
        @(phy_port_vif.reset_start);
        start_over();
        heard = 0;
      end
    join
  endtask

  local task follow_pins();
    forever begin
      sb_packet packet = sb_packet::type_id::create("packet");
      @(link_vif.tx_packets);
      packet.header = link_vif.tx_header;
      if (is_pattern(packet.header)) start_over();
      else if (!packet.is_message()) continue;
      else if (packet.msg_name() == MESSAGE)
        note_sent($realtime - (SB_PACKET_BITS - 0.5) * BIT_TIME);
      else went_on = 1;
    end
  endtask

  local static function bit is_pattern(logic [63:0] header);
    return header == {32{2'b01}} || header == {32{2'b10}};
  endfunction

  local function void start_over();
    sent    = 0;
    behind  = 0;
    went_on = 0;
  endfunction

  local function void note_sent(realtime start);
    if (sent > 0 && heard == 0 && !went_on) check_pause(start);
    if (sent > 0 && heard > 0 && start > heard) begin
      behind++;
      if (behind > most_behind) most_behind = behind;
    end
    sent++;
    last_sent = start;
    if (behind > REACTION)
      `uvm_error("out_of_reset_more", $sformatf(
        {"expected the die to stop once it has received %s at %0.3f us, this is ",
         "message %0d that started after it"}, MESSAGE, heard / 1us, behind))
  endfunction

  local function void check_pause(realtime current_time);
    if (current_time - last_sent > PAUSE)
      `uvm_error("out_of_reset_stops", $sformatf(
        "expected %s again within %0.0f ns until the remote's arrives, actual %0.0f",
        MESSAGE, PAUSE / 1ns, (current_time - last_sent) / 1ns))
  endfunction

  // Pattern of the remote, which begins a new training
  function void write_pattern(sb_packet t);
    heard = 0;
  endfunction

  function void write(sb_packet t);
    if (!t.is_message() || t.msg_name() != MESSAGE || !t.parity_ok() ||
        heard > 0) return;
    if (sent > 0 && !went_on) check_pause($realtime);
    heard = $realtime;
    heard_times++;
  endfunction

  function void report_phase(uvm_phase phase);
    if (heard_times > 0)
      `uvm_info("time_out_of_reset", $sformatf(
        "received %s in %0d trainings, at most %0d of its own started after that",
        MESSAGE, heard_times, most_behind), UVM_LOW)
  endfunction
endclass
