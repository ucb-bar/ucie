typedef enum int {
  VendorUnwrittenWordHeld,
  VendorBusWriteHeld,
  VendorBusWritesPartOfField,
  VendorBusOtherBytesHeld,
  VendorRemoteWriteHeld,
  VendorRemoteWriteDropped,
  VendorProtocolWriteHeld,
  VendorResetAsDescribed,
  VendorHeldInControllerReset,
  VendorHeldInLinkReset,
  VendorClearedByLinkReset,
  VendorWriteDroppedInLinkReset,
  VendorStickyWriteHeldInLinkReset,
  VendorEmptyWordReads0,
  VendorJobReads1UntilTaken,
  VendorStatusShown,
  VendorErrorLogged,
  VendorCommandGivenOnce,
  VendorResultTakenByEachWrite,
  VendorChoicesReachPhy,
  VendorHeaderShowsVendorId
} vendor_rule_e;

// Checks the registers that the spec leaves to the vendor against their
// description, and the values that the PHY gets from them. A read waits for its
// answer, and only writes follow each other directly
class vendor_register_checker extends adapter_checker #(vendor_rule_e);
  localparam int unsigned WORD_BYTES = link_register_model::WORD_BYTES;
  typedef vendor_register::word_t word_t;
  typedef enum int {UserBus, UserRemote, UserProtocolLayer} user_e;

  // "3 is taken as Center"
  localparam bit [1:0] UNUSED_CLOCK_PHASE = 3;
  localparam bit [1:0] CENTER = 0;

  // Limit of the testbench for a pin to show in a register and for the opposite
  // direction
  localparam int unsigned SHOW_CLOCKS = 8;

  uvm_analysis_imp_bus #(register_bus_item, vendor_register_checker) bus_imp;
  uvm_analysis_imp_protocol #(sideband_packet, vendor_register_checker)
      protocol_imp;
  link_register_model model;
  virtual phy_report_if phy_report_vif;

  protected vendor_register registers[bit [ADDRESS_BITS-1:0]];
  local sideband_packet requests[user_e][bit [4:0]];
  local bit in_link_reset;
  local realtime link_reset_moved_at = -1s;

  local realtime shown_at;
  local realtime taken_at;
  local realtime error_at;
  local realtime written_at;

  // Command that the PHY has no use for may be omitted
  local int unsigned given_least[PHY_COMMANDS];
  local int unsigned given_most[PHY_COMMANDS];

  // Waiting results after the writes that removed one
  local int unsigned results_left;

  // Testbench that writes mostly at an edge of the link reset checks little
  localparam int unsigned WRITES_LEAST = 8;
  local int unsigned writes;
  local int unsigned writes_at_reset;

  covergroup accesses with function sample(vendor_event_e last, user_e reader);
    option.per_instance = 1;
    option.comment = "vendor registers, what a read follows";
    events: coverpoint last;
    readers: coverpoint reader;
    both: cross events, readers;
  endgroup

  covergroup commands with function sample(phy_command_e command,
                                           bit is_needed);
    option.per_instance = 1;
    option.comment = "vendor commands, and whether the PHY gets one";
    given: coverpoint command;
    needed: coverpoint is_needed;
  endgroup

  // PHY gets each count from 0 to the maximum
  covergroup words_in_phy with function sample(bit [3:0] tx, bit [3:0] rx);
    option.per_instance = 1;
    option.comment = "counts of words in the PHY, as it gets them";
    transmitted: coverpoint tx;
    received: coverpoint rx;
  endgroup

  covergroup ids_shown with function sample(bit is_of_adapter, bit is_changed);
    option.per_instance = 1;
    option.comment = "Vendor ID in both headers, before and after a write";
    header: coverpoint is_of_adapter;
    changed: coverpoint is_changed;
    both: cross header, changed;
  endgroup

  `uvm_component_utils(vendor_register_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    protocol_imp = new("protocol_imp", this);
    accesses = new();
    commands = new();
    words_in_phy = new();
    ids_shown = new();
    vendor_register_map::fill(registers);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_report_if)::get(this, "", "phy_reports",
                                                    phy_report_vif))
      `uvm_fatal("no_interface", "no phy_report_if named phy_reports")
  endfunction

  virtual function string rule_name(vendor_rule_e rule);
    return rule.name();
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      forever @(phy_report_vif.shown) shown_at = $realtime;
      forever @(phy_report_vif.results_offered) results_left = phy_report_vif.results.size();
      forever begin
        @(posedge phy_report_vif.job_taken);
        taken_at = $realtime;
        registers[TRAIN_JOB].value &= ~registers[TRAIN_JOB].mask_of(VendorFieldKindJob);
      end
    join
  endtask

  virtual function void restart();
    requests.delete();
    foreach (registers[address])
      if (link.registers_survived) registers[address].outlast_reset();
      else registers[address].clear();
    follow_commands();
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    in_link_reset = item.settings.link_reset;
    if (!item.settings.link_reset && !item.past_settings.link_reset) return;
    foreach (registers[address]) registers[address].clear_link();
    follow_commands();
    written_at = $realtime;
    link_reset_moved_at = $realtime;
  endfunction

  local function void follow_commands();
    given_least = phy_report_vif.times_given;
    given_most = phy_report_vif.times_given;
  endfunction

  // "1, the Protocol Layer has seen pl_error"
  virtual function void note_fdi_event(layer_event item);
    if (item.now.pl_error) note_error();
  endfunction

  virtual function void note_fdi_word(layer_flit word);
    if (word.has_error) note_error();
  endfunction

  local function void note_error();
    error_at = $realtime;
    registers[ERROR_LOG].value |= registers[ERROR_LOG].mask_of(VendorFieldKindLogged);
  endfunction

  local function bit has_error_on_its_way(realtime moment);
    return moment < error_at + cfg.crossing_time() +
                    SHOW_CLOCKS * cfg.clock_period;
  endfunction

  // Words that the link register model contains are checked by its own
  // checker. The other words of the first block are for parts that this design
  // doesn't have, so they are reserved and read 0 like the empty vendor words.
  // The link register model leaves the vendor ID in the headers open, so both
  // headers are checked here too
  local function vendor_register find(bit [ADDRESS_BITS-1:0] address);
    if (address < model.block_base[0] ||
        model.find(address) != null && !is_header(address)) return null;
    if (!registers.exists(address)) registers[address] = new(address);
    return registers[address];
  endfunction

  virtual function void write_bus(register_bus_item item);
    vendor_register register = find(item.address);
    if (register == null || item.is_denied !== 0) return;
    if (!item.is_write)
      judge_read(register, item.data, UserBus, item.start_time);
    else if (item.byte_enable != 0)
      write(register, item.data, bits_of(item.byte_enable),
            item.byte_enable == '1 ? VendorEventWrittenOverBus
                                   : VendorEventPartlyWrittenOverBus,
            item.start_time);
  endfunction

  local function void write(vendor_register register, word_t data,
                            word_t enabled, vendor_event_e by,
                            realtime began);
    bit was_enabled = registers[RECALIBRATION_CONTROL].value[0];
    bit met_edge = began <= link_reset_moved_at + cfg.crossing_time();
    register.write(data, enabled, by, in_link_reset, met_edge);
    writes++;
    writes_at_reset += 32'(met_edge);
    if (register.address == ERROR_LOG && has_error_on_its_way($realtime))
      register.known &= ~register.mask_of(VendorFieldKindLogged);
    foreach (COMMAND_WORDS[i])
      if (COMMAND_WORDS[i] == register.address && data[COMMAND_BITS[i]] &&
          enabled[COMMAND_BITS[i]])
        note_command(phy_command_e'(i), was_enabled);
    written_at = $realtime;
  endfunction

  // "Commands count only while train_sts_sw_active is 1", and the command for
  // the eye sweep is an answer. A recalibration starts only in Active and if it
  // is enabled
  local function void note_command(phy_command_e command, bit was_enabled);
    word_t training = phy_report_vif.shown[ShownWordTrainStatus];
    bit is_needed = training[SOFTWARE_TRAINS] && !in_link_reset;
    case (command)
      PhyCommandTrainFinish, PhyCommandTrainRepeat: is_needed &= !training[SWEEP_WAITS];
      PhyCommandRecalibrationStart:
        is_needed = !in_link_reset && was_enabled && is_active(link.rdi) &&
                    registers[RECALIBRATION_CONTROL].value[0] &&
                    !phy_report_vif.shown[ShownWordRecalibrationStatus][0];
      PhyCommandRecalibrationAdjust, PhyCommandRecalibrationFinish: is_needed = 0;
      default: ;
    endcase
    given_most[command]++;
    given_least[command] += 32'(is_needed);
    commands.sample(command, is_needed);
    if (command == PhyCommandTrainPop && is_needed && results_left != 0)
      results_left--;
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (is_register_request(packet.opcode) && packet.direction == SidebandDirectionFromRemote)
      requests[UserRemote][packet.tag] = packet;
    if (is_completion(packet.opcode) && packet.direction == SidebandDirectionToRemote)
      note_completion(packet, UserRemote);
  endfunction

  virtual function void write_protocol(sideband_packet packet);
    if (is_register_request(packet.opcode))
      requests[UserProtocolLayer][packet.tag] = packet;
    if (is_completion(packet.opcode)) note_completion(packet, UserProtocolLayer);
  endfunction

  local function void note_completion(sideband_packet packet, user_e user);
    sideband_packet request;
    if (packet.is_stall() || !requests.exists(user) ||
        !requests[user].exists(packet.tag)) return;
    request = requests[user][packet.tag];
    requests[user].delete(packet.tag);
    if (packet.status != SidebandStatusSuccessfulCompletion ||
        is_configuration_access(request.opcode)) return;
    for (int unsigned i = 0; i < (is_64_bit_request(request.opcode) ? 2 : 1);
         i++) follow_word(request, packet, i, user);
  endfunction

  local function void follow_word(sideband_packet request,
                                  sideband_packet completion,
                                  int unsigned index, user_e user);
    bit [3:0] locator = request.address[23:20];
    bit [WORD_BYTES-1:0] enables = request.byte_enable >> index * WORD_BYTES;
    vendor_register register;
    if (!(locator inside {[1:link_register_model::LOCATORS-1]}) ||
        request.address[19:0] + index * WORD_BYTES >= BLOCK_BYTES) return;
    register = find(model.block_base[locator] + request.address[19:0] +
                    index * WORD_BYTES);
    if (register == null || enables == 0) return;
    if (!is_register_read(request.opcode))
      write(register, request.data >> index * link_register::WORD_BITS,
            bits_of(enables), user == UserRemote ? VendorEventWrittenByRemote
                                                : VendorEventWrittenByProtocol,
            request.start_time);
    else if (enables == '1)
      judge_read(register, completion.data >> index * link_register::WORD_BITS,
                 user, request.start_time);
  endfunction

  local function word_t bits_of(bit [WORD_BYTES-1:0] enables);
    foreach (enables[i])
      bits_of[i * link_register::BYTE_BITS +: link_register::BYTE_BITS] =
          {link_register::BYTE_BITS{enables[i]}};
  endfunction

  protected virtual function void judge_read(vendor_register register,
                                             word_t data, user_e reader,
                                             realtime began);
    word_t apart = register.mask_of(VendorFieldKindShown) |
        register.mask_of(VendorFieldKindLogged) |
                   register.mask_of(VendorFieldKindJob);
    word_t differs = (data ^ register.value) & register.known;
    if (is_header(register.address)) begin
      judge_header(register, data);
      differs &= ~VENDOR_ID_MASK;
    end
    accesses.sample(register.last, reader);
    if (began >= written_at + SHOW_CLOCKS * cfg.clock_period) judge_phy_pins();
    judge_apart(register, data, differs, began);
    judge_held(register, data, differs & ~apart);
    note_read(register, data, began);
  endfunction

  local function bit is_header(bit [ADDRESS_BITS-1:0] address);
    return address inside {PHY_VENDOR_BASE, ADAPTER_VENDOR_BASE};
  endfunction

  local function void judge_header(vendor_register register, word_t data);
    vendor_register vendor_id = registers[VENDOR_ID];
    word_t compared = VENDOR_ID_MASK & vendor_id.known;
    ids_shown.sample(register.address == ADAPTER_VENDOR_BASE,
                     vendor_id.value != vendor_id.start);
    `AGENT_CHECK_RULE(VendorHeaderShowsVendorId,
                ((data ^ vendor_id.value) & compared) == 0,
                ("expected the header at 0x%0h to show ID 0x%0h, actual 0x%0h",
                 register.address, vendor_id.value, data))
  endfunction

  local function void judge_held(vendor_register register, word_t data,
                                 word_t differs);
    if (register.is_empty()) begin
      judge(VendorEmptyWordReads0, register, data, data);
      return;
    end
    case (register.last)
      VendorEventWrittenOverBus:  judge(VendorBusWriteHeld, register, data, differs);
      VendorEventWrittenByRemote: judge(VendorRemoteWriteHeld, register, data, differs);
      VendorEventRefusedFromRemote:
        judge(VendorRemoteWriteDropped, register, data, differs);
      VendorEventWrittenByProtocol: judge(VendorProtocolWriteHeld, register, data, differs);
      VendorEventAfterReset:        judge(VendorResetAsDescribed, register, data, differs);
      VendorEventAfterControllerReset:
        judge(VendorHeldInControllerReset, register, data, differs);
      VendorEventPartlyWrittenOverBus: begin
        judge(VendorBusOtherBytesHeld, register, data,
              differs & ~register.enabled);
        judge(VendorBusWritesPartOfField, register, data,
              differs & register.enabled);
      end
      VendorEventAfterLinkReset: begin
        word_t sticky = register.kept_in_link_reset();
        judge(VendorHeldInLinkReset, register, data, differs & sticky);
        judge(VendorClearedByLinkReset, register, data, differs & ~sticky);
      end
      VendorEventWrittenInLinkReset: begin
        word_t sticky = register.kept_in_link_reset();
        judge(VendorStickyWriteHeldInLinkReset, register, data,
              differs & sticky);
        judge(VendorWriteDroppedInLinkReset, register, data, differs & ~sticky);
      end
      default: judge(VendorUnwrittenWordHeld, register, data, differs);
    endcase
  endfunction

  local function void judge(vendor_rule_e rule, vendor_register register,
                            word_t data, word_t differs);
    `AGENT_CHECK_RULE(rule, differs == 0,
                ("expected 0x%0h to read 0x%0h, actual 0x%0h", register.address,
                 register.value, data))
  endfunction

  // Fields that hardware changes too
  local function void judge_apart(vendor_register register, word_t data,
                                  word_t differs, realtime began);
    word_t job = register.mask_of(VendorFieldKindJob);
    word_t log = register.mask_of(VendorFieldKindLogged);
    realtime settle_time = SHOW_CLOCKS * cfg.clock_period;
    if (job != 0 && began >= taken_at + settle_time)
      judge(VendorJobReads1UntilTaken, register, data, differs & job);
    if (log != 0 && !has_error_on_its_way(began))
      judge(VendorErrorLogged, register, data, differs & log);

    // Flags of the trainer have a separate checker
    if (register.address == SHOWN_WORDS[ShownWordTrainStatus]) begin
      if (phy_report_vif.plays_results && began >= written_at + settle_time)
        judge_results(data[RESULT_COUNT +: RESULT_COUNT_BITS]);
      data &= ~TRAINER_FLAG_BITS;
    end
    if (register.mask_of(VendorFieldKindShown) != 0 && began >= shown_at + settle_time)
      foreach (SHOWN_WORDS[i])
        if (SHOWN_WORDS[i] == register.address)
          `AGENT_CHECK_RULE(VendorStatusShown, data == shown_word(i),
                      ("expected 0x%0h to show 0x%0h, actual 0x%0h",
                       register.address, shown_word(i), data))
  endfunction

  // "Read it, then write train_ctrl_fifo_pop for the next one." Each write
  // removes one, "also two in consecutive clocks"
  local function void judge_results(int unsigned waiting);
    `AGENT_CHECK_RULE(VendorResultTakenByEachWrite, waiting == results_left,
                ("expected %0d results to wait after the writes, actual %0d",
                 results_left, waiting))
  endfunction

  // Both words of a result contain its number
  local function word_t shown_word(int unsigned index);
    word_t word = phy_report_vif.shown[index];
    if (index == ShownWordResultHigh)
      word[RESULT_NUMBER +: 4] = phy_report_vif.shown[ShownWordResultLow][RESULT_NUMBER +: 4];
    return word & SHOWN_BITS[index];
  endfunction

  // Error in flight will show later
  local function void note_read(vendor_register register, word_t data,
                                realtime began);
    word_t log = register.mask_of(VendorFieldKindLogged);
    word_t kept = register.known;
    register.note_read(data);
    if (log == 0 || !has_error_on_its_way(began)) return;
    register.value |= log;
    register.known &= kept | ~log;
  endfunction

  protected virtual function void judge_phy_pins();
    phy_choices_s expected = expected_choices();
    int unsigned times_given[PHY_COMMANDS] = seen_commands();
    phy_choices_s choices = seen_choices();
    phy_choices_s known = known_choices();
    foreach (given_most[i])
      `AGENT_CHECK_RULE(VendorCommandGivenOnce,
                  times_given[i] inside
                      {[given_least[i]:given_most[i]]},
                  ("expected %0d to %0d times %s, actual %0d", given_least[i],
                   given_most[i], phy_command_name(i), times_given[i]))
    follow_commands();
    if (known.tx_words == '1 && known.rx_words == '1)
      words_in_phy.sample(choices.tx_words, choices.rx_words);
    `AGENT_CHECK_RULE(VendorChoicesReachPhy, ((choices ^ expected) & known) === '0,
                ("expected the PHY to get %p, actual %p", expected,
                 choices))
  endfunction

  typedef int unsigned times_t[PHY_COMMANDS];

  protected virtual function times_t seen_commands();
    return phy_report_vif.times_given;
  endfunction

  protected virtual function phy_choices_s seen_choices();
    return phy_report_vif.choices;
  endfunction

  local function string phy_command_name(int unsigned index);
    phy_command_e command = phy_command_e'(index);
    return command.name();
  endfunction

  local function phy_choices_s expected_choices();
    phy_choices_s expected = choices_of(0);
    if (expected.job[2:1] == UNUSED_CLOCK_PHASE) expected.job[2:1] = CENTER;
    return expected;
  endfunction

  // Write that coincided with an edge of the link reset may have been
  // dropped, so its bits are unknown until the next read
  local function phy_choices_s known_choices();
    phy_choices_s open = choices_of(1);
    if (open.job[2:1] != 0) open.job[2:1] = '1;
    return ~open;
  endfunction

  // Register bits that the PHY gets, or a mask of the unknown ones
  local function phy_choices_s choices_of(bit of_open);
    phy_choices_s choices;
    word_t integration = bits_or_open(LINK_INTEGRATION, of_open);
    word_t mode = bits_or_open(TRAIN_MODE, of_open);
    word_t job = bits_or_open(TRAIN_JOB, of_open);
    word_t edges = bits_or_open(TRAIN_EDGES, of_open);
    word_t training = bits_or_open(TRAIN_TIMING, of_open);
    word_t handshake = bits_or_open(HANDSHAKE_TIMER, of_open);
    word_t in_reset = bits_or_open(RESET_TIMER, of_open);
    word_t in_linkerror = bits_or_open(LINKERROR_TIMER, of_open);
    word_t recalibration = bits_or_open(RECALIBRATION_CONTROL, of_open);
    word_t protocol = bits_or_open(PROTOCOL_CONTROL, of_open);
    word_t phy_words = bits_or_open(PHY_WORDS, of_open);
    choices.postamble_words = integration[5:1];
    choices.clock_parks_low = integration[6];
    choices.finishes_by_itself = mode[1];
    choices.hardware_uses_full_rate = mode[3];
    choices.finish_watermark = mode[31:8];
    choices.job = job[7:0];
    choices.edges = edges[15:0];
    choices.train_clocks = training[31:8];
    choices.handshake_clocks = handshake[23:0];
    choices.reset_clocks = in_reset[23:0];
    choices.linkerror_clocks = in_linkerror[23:0];
    choices.software_gives_jobs = mode[0];
    choices.tests_follow_setup = mode[4];
    choices.may_recalibrate = recalibration[0];
    choices.adjustment = recalibration[24:16];
    choices.wants_linkreset = protocol[0];
    choices.wants_disabled = protocol[1];
    choices.wants_linkerror = protocol[2];
    choices.tx_words = phy_words[TX_WORDS_LSB +: WORDS_IN_PHY_BITS];
    choices.rx_words = phy_words[RX_WORDS_LSB +: WORDS_IN_PHY_BITS];
    return choices;
  endfunction

  local function word_t bits_or_open(bit [ADDRESS_BITS-1:0] address,
                                      bit of_open);
    return of_open ? registers[address].met_reset : registers[address].value;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (writes >= WRITES_LEAST && writes_at_reset * 2 > writes)
      `uvm_error("writes_at_reset", $sformatf(
          "expected at most half of %0d writes at an edge of the reset, %s %0d",
          writes, "actual", writes_at_reset))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (writes_at_reset != 0)
      `uvm_info("writes_at_reset", $sformatf(
          "%0d of %0d writes met an edge of the link reset", writes_at_reset,
          writes), UVM_LOW)
  endfunction
endclass
