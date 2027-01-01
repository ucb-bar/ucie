// Sends one legal packet that isn't a completion in Active, followed by a legal
// completion. The first packet is one error, and the second one is none. The
// first packet is either complete and directly followed by the completion, or
// cut off by a gap, within its header or after the chosen number of data
// phases.
class protocol_unexpected_packet_sequence extends protocol_base_sequence;
  bit [4:0] opcode;
  bit is_cut;
  bit is_cut_in_header;
  bit has_bad_data_parity;
  int unsigned data_phases;
  protocol_adapter_driver driver;
  protocol_broken_header_checker judge;

  // Long enough for the resulting LinkError and its report
  localparam int unsigned SILENCE_PATIENCES = 3;
  localparam int unsigned DISTANCE_MOST = 60;
  localparam int unsigned GAP = 100;

  `uvm_object_utils(protocol_unexpected_packet_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    set_enables('1);
    clear_requests();
    p_sequencer.permission.shows_presence = 1;
    set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);
    #($urandom_range(DISTANCE_MOST) * 1ns);
    if (is_cut_in_header) begin
      send_partial_header();
      return;
    end
    judge.start_packet($sformatf("opcode 0b%05b%s", opcode,
        is_cut ? $sformatf(" cut after %0d data phases", data_phases) : ""));
    if (is_cut) begin
      send_cut();
      #(GAP * 1ns);
    end else
      send(opcode, has_bad_data_parity);
    send(SidebandOpcodeCompletionWithoutData);
    #(SILENCE_PATIENCES * p_sequencer.cfg.patience());
    judge.end_packet();
  endtask

  // Next packet must not be interpreted as the rest of this header
  local task send_partial_header();
    judge.start_packet("the first phase of a header");
    driver.send_phase_alone(opcode);
    #(SILENCE_PATIENCES * p_sequencer.cfg.patience());
    judge.end_partial_header();
    judge.start_packet("a completion after part of a header");
    send(SidebandOpcodeCompletionWithoutData);
    #(SILENCE_PATIENCES * p_sequencer.cfg.patience());
    judge.end_accepted_packet();
  endtask

  // Only for an opcode without data, so the data parity in the header is 0
  local task send_cut();
    bit [HEADER_BITS-1:0] header;
    sideband_packet sound = sideband_packet::type_id::create("sound");
    if (!sound.randomize() with {location == SidebandLocationFdi;
                                 opcode == SidebandOpcodeCompletionWithoutData;})
      `uvm_fatal("randomize", "header")
    sound.opcode = sideband_opcode_e'(opcode);
    sound.set_fixed_route(SidebandLayerAdapter, 0);
    header = sound.pack_header();
    driver.send_header_alone(header);
    repeat (data_phases) driver.send_phase_alone($urandom);
  endtask

  // Opcode without data has a data parity too, which may be the second error
  local task send(bit [4:0] code, bit has_bad_parity = 0);
    layer_packet_sequence sending =
        layer_packet_sequence::type_id::create("sending");
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {location == SidebandLocationFdi;
                                  opcode == SidebandOpcodeCompletionWithoutData;})
      `uvm_fatal("randomize", "packet")
    packet.opcode = sideband_opcode_e'(code);
    packet.set_fixed_route(SidebandLayerAdapter, 0);
    if (has_bad_parity) packet.error = SidebandErrorBadDataParity;
    if (is_message(code)) begin
      packet.message_code = 0;
      packet.message_subcode = 0;
    end
    sending.packet = packet;
    sending.start(p_sequencer.fdi_sequencer, this);
  endtask
endclass
