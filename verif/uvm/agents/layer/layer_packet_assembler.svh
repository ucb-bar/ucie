// Assembles packets from the phases of one direction of the configuration bus
class layer_packet_assembler extends uvm_object;
  int unsigned     width;

  // For the lengths of packets that this agent sends itself
  layer_link_status link;

  local bit [63:0] words[2];
  local int unsigned phases;
  local int unsigned length;

  `uvm_object_utils(layer_packet_assembler)

  function new(string name = "");
    super.new(name);
  endfunction

  function void restart();
    phases = 0;
  endfunction

  // Last packet was longer than its opcode announced
  function bit has_leftover();
    return length > HEADER_BITS / width && !carries_data(words[0][4:0]);
  endfunction

  function bit had_data_phases();
    return length > HEADER_BITS / width;
  endfunction

  function bit is_inside_packet();
    return phases != 0;
  endfunction

  // Returns 1 with the whole packet after its last phase
  function bit add_phase(logic [CONFIG_WIDTH_MAX-1:0] phase,
                         output bit [63:0] header, output bit [63:0] data);
    int unsigned phases_per_word = HEADER_BITS / width;
    int unsigned offset = (phases % phases_per_word) * width;
    bit is_data = phases >= phases_per_word;
    if (phases == 0) words = '{0, 0};
    for (int unsigned i = 0; i < width; i++)
      words[is_data][offset+i] = phase[i];
    phases++;
    if (phases < phases_per_word) return 0;
    if (phases == phases_per_word) length = find_length(phases_per_word);
    if (phases < length) return 0;
    header = words[0];
    data = words[1];
    phases = 0;
    return 1;
  endfunction

  local function int unsigned find_length(int unsigned phases_per_word);
    if (link != null && link.spoiled_lengths.size() != 0 &&
        (sideband_packet::is_header_spoiled(words[0]) ||
         !is_supported_opcode(words[0][4:0])))
      return link.spoiled_lengths.pop_front();
    return carries_data(words[0][4:0]) ? 2 * phases_per_word : phases_per_word;
  endfunction
endclass
