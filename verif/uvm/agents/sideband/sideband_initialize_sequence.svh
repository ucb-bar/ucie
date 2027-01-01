// Initializes the serial sideband like a remote on a Standard Package
class sideband_initialize_sequence extends sideband_base_sequence;
  // Detection needs two patterns of 64 bits. Four more follow, as the other die
  // may leave reset later.
  localparam int unsigned PATTERNS_TO_DETECT = 2;
  localparam int unsigned PATTERNS_AFTER_DETECTION = 4;

  local bit is_detected;
  local bit partner_is_out_of_reset;
  local bit partner_is_done;
  local bit is_done;
  local int unsigned patterns_seen;

  `uvm_object_utils(sideband_initialize_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    fork begin
      fork
        watch_partner();
      join_none
      while (!is_detected) send_pattern();
      repeat (PATTERNS_AFTER_DETECTION) send_pattern();

      // Message is sent at least once, even if the other side's was already
      // received
      do send_message(SidebandMsgSbInitOutOfReset, 1);
      while (!partner_is_out_of_reset);
      send_message(SidebandMsgSbInitDoneReq);
      wait (partner_is_done);
      send_message(SidebandMsgSbInitDoneResp);
      wait (is_done);
      disable fork;
    end join
  endtask

  local task send_pattern();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.is_clock_pattern = 1;
    send_packet(packet);
  endtask

  local task watch_partner();
    sideband_packet packet;
    forever begin
      heard.get(packet);
      if (packet.direction != SidebandDirectionToRemote) continue;
      if (packet.is_clock_pattern) patterns_seen++;
      is_detected = patterns_seen >= PATTERNS_TO_DETECT;
      case (packet.message)
        SidebandMsgSbInitOutOfReset: partner_is_out_of_reset = 1;
        SidebandMsgSbInitDoneReq:    partner_is_done = 1;
        SidebandMsgSbInitDoneResp:   is_done = 1;
        default:                     ;
      endcase
    end
  endtask
endclass
