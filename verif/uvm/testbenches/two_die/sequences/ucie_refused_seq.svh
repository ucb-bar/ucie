// Software that accesses registers the far die doesn't have, or in ways the
// spec doesn't allow. The answer has to be Unsupported Request each time, and
// no register of the far die may change. The far die does have a register for
// its capabilities, so a write to it succeeds and changes nothing.
class ucie_refused_seq extends ucie_mailbox_seq;
  // Location of a block of registers in the far die's own map
  typedef struct {
    bit            config_space;
    logic [3:0]    locator;
    uvm_reg_addr_t base;
    int unsigned   size;
  } reg_block_t;

  // Wrapper's own controls, which aren't part of the link's registers
  localparam string WRAPPER_WORDS [] = '{
    "ucieLinkReset", "uciePwrGood", "ucieControllerRst"};

  localparam int OFFSET_BITS = 20;

  // Minimum number of address bits kept by a calculation that drops upper bits
  // by mistake
  localparam int LEAST_BITS = 14;
  localparam int LOCATORS   = 16;

  // Requests that change on the wire start as accesses to these two
  localparam int DVSEC_TARGET  = 0;
  localparam int MEMORY_TARGET = 2;

  // Wires that carry this die's requests, and the ones with the answers
  virtual link_if    link_vif;
  virtual link_if    answer_link_vif;
  reg_access_checker chk;

  // Tries of each kind, besides the fixed list for the wrapper
  int unsigned       tries = 8;

  local reg_block_t    blocks [$];

  // Capabilities of a die, which only its own software may set. Each has 32
  // bits, as PHY Control shares a word with one of them.
  local target_t       capabilities [$];
  local uvm_reg_data_t settings     [string];

  // Refusals by this die itself, for each kind
  local int unsigned   kept_back [string];

  `uvm_object_utils(ucie_refused_seq)

  function new(string name = "");
    super.new(name);
    polling = MailboxPollAlways;
    capabilities.push_back('{"dvsec_id", 1, 24'h00_000c, '0});
    capabilities.push_back('{"phy_cap_rsvd_2_0", 0, 24'h00_1000, '0});
    capabilities.push_back('{"part_cap_rsvd_2_0", 0, 24'h10_0098, '0});
    blocks.push_back('{1, 4'h0, 'h4000, 'h1000});
    blocks.push_back('{0, 4'h0, 'h5000, 'h2000});
    blocks.push_back('{0, 4'h1, 'h7000, 'h1000});
    blocks.push_back('{0, 4'h2, 'h8000, 'h1000});
  endfunction

  task body();
    remember();
    for (int try_index = 0; try_index < tries && !hangs; try_index++) begin
      try_locator($urandom_range(1), $urandom_range(14, 4));
      try_locator(0, 4'h3);
      try_locator($urandom_range(1), 4'hf);
      try_locator(1, $urandom_range(14, 1));
      try_no_register();
      try_reserved_bits();
      try_poisoned();
      try_poisoned_answer();
      try_capability();
      try_destination();
      try_allowed();
    end
    compare("the refused accesses");
    try_wrapper();
    compare("the accesses aimed at the wrapper");
    foreach (kept_back[description])
      `uvm_info("mailbox_access", $sformatf(
        "%0d times this die refused %s itself, without a request",
        kept_back[description], description), UVM_LOW)
  endtask

  // One access that must be refused
  local task refuse(
    string description, bit write, bit config_space, bit wide, logic [23:0] address,
    logic [63:0] data
  );
    logic [4:0]    opcode = '0;
    uvm_reg_data_t answer, low, high;
    mailbox_status_e status;
    int unsigned     earlier = chk.refused;
    if (hangs) return;
    opcode[WRITE_BIT]  = write;
    opcode[CONFIG_BIT] = config_space;
    opcode[WIDE_BIT]   = wide;
    transfer(opcode, wide ? '1 : 'hf, address, data, answer, status);
    if (hangs) return;
    if (status != MailboxStatusUnsupported)
      `uvm_error("mailbox_refuse", $sformatf(
        "expected Unsupported Request for %s, opcode %b at 0x%0h gave status %b",
        description, opcode, address, status))

    // This die may detect on its own that a request can't succeed, and then no
    // header returns to be logged
    if (chk.refused == earlier) begin
      kept_back[description]++;
      chk.note_kept_back();
      return;
    end
    read_field("corr_err_mask", "header_log1_lo", low);
    read_field("header_log1_hi", "header_log1_hi", high);
    if ({high[31:0], low[31:0]} !== chk.refused_header)
      `uvm_error("mailbox_log_header", $sformatf(
        "expected header 0x%0h in Header Log 1 after %s, actual 0x%0h",
        chk.refused_header, description, {high[31:0], low[31:0]}))
  endtask

  // Mailbox still has to work between the refusals
  local task try_allowed();
    target_t target = targets[$urandom_range(targets.size() - 1)];
    if (hangs) return;
    access(target);
    if (settings.exists(target.word)) remember_word(target.word);
  endtask

  local task try_locator(bit config_space, logic [3:0] locator);
    string       description = $sformatf("register locator %h", locator);
    logic [23:0] address     = {locator, 20'h0_0008};
    refuse(description, $urandom_range(1), config_space, $urandom_range(1), address,
           {$urandom, $urandom});
    refuse_far(description, $urandom_range(1), config_space, $urandom_range(1),
               address);
  endtask

  // Remote may send requests that this die refuses itself. A valid request is
  // therefore sent, and its address changes on the wire.
  local task refuse_far(
    string description, bit write, bit config_space, bit wide, logic [23:0] address
  );
    logic [4:0]  opcode = '0;
    logic [23:0] change;
    sb_edit_t    edit   = '0;
    target_t     target = targets[config_space ? DVSEC_TARGET : MEMORY_TARGET];
    opcode[WRITE_BIT]  = write;
    opcode[CONFIG_BIT] = config_space;
    opcode[WIDE_BIT]   = wide;
    change             = address ^ target.address;
    edit.flip          = 64'(change) << sb_packet::ADDRESS_BIT;
    if (^change) edit.flip[sb_packet::CP_BIT] = 1;
    edit.match = 64'(opcode);
    edit.care  = 64'h1f;
    refuse_edited(description, target, opcode, edit);
  endtask

  // Far die receives a different request from the one of software. Its
  // answer repeats that request, so the same bits are changed back on the wire.
  // Otherwise this die wouldn't recognize the answer.
  local task refuse_edited(
    string description, target_t target, logic [4:0] opcode, sb_edit_t edit
  );
    sb_edit_t back = '0;
    if (hangs) return;
    back.data_flip = edit.flip;
    back.match     = 64'(sb_packet::OP_CPL_64);
    back.care      = 64'h1f;
    chk.edited     = edit.flip;
    link_vif.edit_packet(edit);
    answer_link_vif.edit_packet(back);
    refuse(description, opcode[WRITE_BIT], opcode[CONFIG_BIT], opcode[WIDE_BIT],
           target.address, '1);
    chk.edited = '0;
    if (link_vif.sb_edits_made != link_vif.sb_edits_asked ||
        answer_link_vif.sb_edits_made != answer_link_vif.sb_edits_asked)
      `uvm_error("mailbox_edit", {"the change never went in for ", description})
    compare_word(target.word, description);
  endtask

  // Addresses inside a block, or past its end where another block follows in
  // the map
  local task try_no_register();
    reg_block_t    register_block = blocks[$urandom_range(blocks.size() - 1)];
    uvm_reg_addr_t offset;
    do
      offset = UCIE_WORD_BYTES * $urandom_range(
        (register_block.config_space ? register_block.size : 4 * register_block.size)
            / UCIE_WORD_BYTES - 1);
    while (offset < register_block.size && far_regs.has_word(register_block.base + offset));
    refuse("an address without a register", $urandom_range(1), register_block.config_space,
           $urandom_range(1), {register_block.locator, OFFSET_BITS'(offset)},
           {$urandom, $urandom});
    refuse_far("an address without a register", $urandom_range(1),
               register_block.config_space, $urandom_range(1),
               {register_block.locator, OFFSET_BITS'(offset)});
  endtask

  // Lowest address bits are reserved, so an access that sets some of them
  // must not be refused. This die may clear them before it sends the request,
  // so they are also set on the wire.
  local task try_reserved_bits();
    target_t  target = targets[$urandom_range(targets.size() - 1)];
    bit       wide   = $urandom_range(1);
    sb_edit_t edit   = '0;
    if (hangs) return;
    access(target, .odd(1));
    if (hangs) return;
    edit.flip = {$urandom, $urandom} & sb_packet::RESERVED_BITS;
    edit.flip[sb_packet::ADDRESS_BIT +: 3] = $urandom_range(wide ? 7 : 3, 1);
    edit.flip[sb_packet::CP_BIT] = ^edit.flip;
    edit.match[WIDE_BIT]         = wide;
    edit.care                    = sb_packet::NO_REQUEST_BIT;
    edit.care[WIDE_BIT]          = 1;
    chk.edited                   = edit.flip;
    link_vif.edit_packet(edit);
    access(target, wide);
    chk.edited = '0;
    if (link_vif.sb_edits_made != link_vif.sb_edits_asked)
      `uvm_error("mailbox_edit", "the reserved bits never went in")
    if (settings.exists(target.word)) remember_word(target.word);
  endtask

  // Only hardware sets the poison bit, so it is set on the wire
  local task try_poisoned();
    target_t    target;
    logic [4:0] opcode = '0;
    sb_edit_t   edit   = '0;
    do          target = targets[$urandom_range(targets.size() - 1)];
    while (target.writable == 0);
    opcode[WRITE_BIT]  = 1;
    opcode[CONFIG_BIT] = target.config_space;
    opcode[WIDE_BIT]   = $urandom_range(1);
    edit.flip          = (64'd1 << sb_packet::EP_BIT) | (64'd1 << sb_packet::CP_BIT);
    edit.match         = 64'(opcode);
    edit.care          = 64'h1f;
    refuse_edited("poisoned data", target, opcode, edit);
  endtask

  // Completer marks its data as bad, so the read can't have succeeded. The
  // status register has no code for poison.
  local task try_poisoned_answer();
    target_t         target = targets[$urandom_range(targets.size() - 1)];
    bit              wide   = $urandom_range(1);
    logic [4:0]      opcode = '0;
    sb_edit_t        edit   = '0;
    uvm_reg_data_t   answer;
    mailbox_status_e status;
    if (hangs) return;
    opcode[CONFIG_BIT] = target.config_space;
    opcode[WIDE_BIT]   = wide;
    edit.flip          = (64'd1 << sb_packet::EP_BIT) | (64'd1 << sb_packet::CP_BIT);
    edit.match         = 64'(wide ? sb_packet::OP_CPL_64 : sb_packet::OP_CPL_32);
    edit.care          = 64'h1f;
    answer_link_vif.edit_packet(edit);
    transfer(opcode, wide ? '1 : 'hf, target.address, '0, answer, status);
    if (hangs) return;
    if (answer_link_vif.sb_edits_made != answer_link_vif.sb_edits_asked)
      `uvm_error("mailbox_edit", "the poison never went into the answer")
    if (status == MailboxStatusSuccess)
      `uvm_error("mailbox_poison", $sformatf(
        "expected no success for a poisoned answer to %b at 0x%0h, got data 0x%0h",
        opcode, target.address, answer))
  endtask

  local task try_capability();
    target_t       target =
      capabilities[$urandom_range(capabilities.size() - 1)];
    int         shift  = target.address & HALF_BYTES ? HALF_BITS : 0;
    logic [4:0] opcode = '0;
    uvm_reg_data_t earlier, later, answer;
    mailbox_status_e       status;
    if (hangs) return;
    opcode[WRITE_BIT]  = 1;
    opcode[CONFIG_BIT] = target.config_space;
    read_far(target.word, earlier);

    // Every bit is inverted, so an accepted write always shows
    transfer(opcode, 'hf, target.address, 32'(~(earlier >> shift)), answer,
             status);
    if (hangs) return;
    read_far(target.word, later);
    if (status != MailboxStatusSuccess)
      `uvm_error("mailbox_write_status", $sformatf(
        "expected a write of %s to succeed, the status is %b", target.word,
        status))
    if (32'(later >> shift) !== 32'(earlier >> shift))
      `uvm_error("capability_word", $sformatf(
        "expected %s of the far die to stay 0x%0h for its remote, actual 0x%0h",
        target.word, earlier, later))
  endtask

  // Only the top bit of the destination counts in a request. If it is clear the
  // request addresses no remote die, which the spec doesn't define on the link.
  local task try_destination();
    target_t    target = targets[$urandom_range(targets.size() - 1)];
    logic [4:0] opcode = '0;
    sb_edit_t   edit   = '0;
    opcode[WRITE_BIT]  = $urandom_range(1);
    opcode[CONFIG_BIT] = target.config_space;
    opcode[WIDE_BIT]   = $urandom_range(1);
    edit.flip[sb_packet::DESTINATION_BIT +: 3] = {1'b1, 2'($urandom)};
    edit.flip[sb_packet::CP_BIT] = ^edit.flip;
    edit.match                   = 64'(opcode);
    edit.care                    = 64'h1f;
    refuse_edited("a request for no remote die", target, opcode, edit);
  endtask

  // Every locator with the unchanged offset, and every block with the offset
  // that wraps around to it when only the lower bits count
  local task try_wrapper();
    bit tried [logic [24:0]];
    foreach (WRAPPER_WORDS[i]) begin
      uvm_reg_addr_t offset = far_regs.word(WRAPPER_WORDS[i]).get_offset();
      for (int locator = 0; locator < LOCATORS; locator++) begin
        tried[{1'b0, 4'(locator), OFFSET_BITS'(offset)}] = 1;
        tried[{1'b1, 4'(locator), OFFSET_BITS'(offset)}] = 1;
      end
      foreach (blocks[register_block])
        for (int bits = LEAST_BITS; bits <= OFFSET_BITS; bits++)
          tried[{blocks[register_block].config_space, blocks[register_block].locator,
                 OFFSET_BITS'((offset - blocks[register_block].base) % (1 << bits))}] = 1;
    end
    foreach (tried[try_index]) begin
      if (reaches_register(try_index[24], try_index[23:0])) continue;
      refuse("an address of the wrapper", 0, try_index[24], 1, try_index[23:0], '0);
      refuse("an address of the wrapper", 1, try_index[24], 1, try_index[23:0], '1);
      refuse_far("an address of the wrapper", 0, try_index[24], 1, try_index[23:0]);
      refuse_far("an address of the wrapper", 1, try_index[24], 1, try_index[23:0]);
    end
    `uvm_info("mailbox_access", $sformatf(
      "%0d addresses that could wrap around to the wrapper tried",
      tried.size()), UVM_LOW)
  endtask

  // Configuration space has 12 bits of offset, the rest is reserved
  local function bit reaches_register(bit config_space, logic [23:0] address);
    foreach (blocks[register_block]) begin
      uvm_reg_addr_t offset = config_space ? address[11:0] : address[19:0];
      if (blocks[register_block].config_space == config_space &&
          blocks[register_block].locator == address[23:20] &&
              offset < blocks[register_block].size &&
          far_regs.has_word(blocks[register_block].base + offset)) return 1;
    end
    return 0;
  endfunction

  // All values that the far die's software has set
  local task remember();
    uvm_reg words [$];
    far_regs.get_registers(words);
    foreach (words[i]) begin
      ucie_reg_word word;
      void'($cast(word, words[i]));
      if (word.kept_mask() != 0) remember_word(word.get_name());
    end
  endtask

  local task remember_word(string name);
    uvm_reg_data_t value;
    read_far(name, value);
    settings[name] = value & far_regs.word(name).kept_mask();
  endtask

  local task compare(string description);
    foreach (settings[name]) compare_word(name, description);
    `uvm_info("mailbox_access", $sformatf(
      "%0d words of the far die compared after %s", settings.size(), description),
      UVM_LOW)
  endtask

  local task compare_word(string name, string description);
    uvm_reg_data_t value;
    if (hangs || !settings.exists(name)) return;
    read_far(name, value);
    value &= far_regs.word(name).kept_mask();
    if (value != settings[name])
      `uvm_error("mailbox_spill", $sformatf(
        "expected %s of the far die to stay 0x%0h after %s, actual 0x%0h", name,
        settings[name], description, value))
  endtask
endclass
