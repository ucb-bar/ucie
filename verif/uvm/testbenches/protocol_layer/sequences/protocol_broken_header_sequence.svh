// Sends one header with one inverted opcode bit in Active, followed by silence
class protocol_broken_header_sequence extends protocol_base_sequence;
  bit [4:0] opcode;
  int unsigned wrong_bit;
  protocol_adapter_driver driver;
  protocol_broken_header_checker judge;

  // Long enough for the resulting LinkError and its report
  localparam int unsigned SILENCE_PATIENCES = 3;
  localparam int unsigned DISTANCE_MOST = 60;

  `uvm_object_utils(protocol_broken_header_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    bit [HEADER_BITS-1:0] header;
    set_enables('1);
    clear_requests();
    p_sequencer.permission.shows_presence = 1;
    set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);
    #($urandom_range(DISTANCE_MOST) * 1ns);
    header = make_header();
    judge.start_packet($sformatf("opcode 0b%05b read as 0b%05b", opcode,
                                 header[4:0]));
    driver.send_header_alone(header);
    #(SILENCE_PATIENCES * p_sequencer.cfg.patience());
    judge.end_packet();
  endtask

  // Header that is legal for the opcode, so the parity is its only error
  local function bit [HEADER_BITS-1:0] make_header();
    bit [HEADER_BITS-1:0] header;
    sideband_packet sound = sideband_packet::type_id::create("sound");
    if (!sound.randomize() with {location == SidebandLocationFdi;
                                 opcode == SidebandOpcodeCompletionWithoutData;})
      `uvm_fatal("randomize", "header")
    sound.opcode = sideband_opcode_e'(opcode);
    sound.set_fixed_route(0, SidebandLayerAdapter);
    if (opcode == SidebandOpcodeMessageWithoutData) begin
      sound.message_code = 0;
      sound.message_subcode = 0;
    end
    header = sound.pack_header();
    header[wrong_bit] = !header[wrong_bit];
    return header;
  endfunction
endclass
