// Faults that take their target from the command line, so that one build serves
// many checks. The moment is set by these arguments, followed by WAIT_NS:
// - AT_STATE is a training state of die A, as shown by its messages
// - IN_LTSM is a state that its PHY reports
// - AT_START is the first edge of its sideband clock, which a reset can cause
// - IN_PATTERN is the end of its first pattern
// - IN_DEBUG is a test that is set for debug
// - AT_RDI is a state on RDI of die RDI_DIE, and THEN_RDI one that follows it
// - ASKED_DOWN is a down request of an Adapter to its PHY
// - UPON is a message of the die UPON_DIE, with ~ in place of each space
// - WROTE_IN is a word in which software of the die WROTE_ON writes 1, or
//   WROTE_AS, to the field WROTE, or any value with WROTE_ANY
// - IN_WORDS is the time when the testbench sends whole words on die A
// - RETRAIN_OVER is the time when software has read that a retrain is over and
//   is about to request the next one
//
// FROM selects the die that sends a message. With FROM_EITHER it is the first
// die that sends one.

task automatic wait_for_moment();
  string      name;
  int         die_name = 0;
  int         ns       = 0;
  int         rdi_die  = 0;
  logic [3:0] rdi;
  logic [4:0] ltsm;
  void'($value$plusargs("RDI_DIE=%d", rdi_die));
  if ($value$plusargs("AT_STATE=%s", name))
    while (step_name(vsequencer.cfg.log[0].state()) != name) #(1ns);
  if ($test$plusargs("ASKED_DOWN")) wait_asked_down();
  if ($value$plusargs("IN_LTSM=%h", ltsm))
    while (vsequencer.cfg.phy_log_vif[0].ltsm_state !== ltsm) #(1ns);
  if ($test$plusargs("AT_START")) @(posedge tb.a_link.tx_sb_clk);
  if ($test$plusargs("IN_PATTERN")) wait_first_pattern();
  if ($test$plusargs("IN_DEBUG"))
    while (!vsequencer.cfg.debug_test[0].runs) #(1ns);
  if ($value$plusargs("AT_RDI=%h", rdi))
    while (vsequencer.cfg.phy_log_vif[rdi_die].rdi_state !== rdi) #(1ns);
  if ($value$plusargs("THEN_RDI=%h", rdi))
    while (vsequencer.cfg.phy_log_vif[rdi_die].rdi_state !== rdi) #(1ns);
  if ($test$plusargs("WROTE_IN=")) wait_for_write();
  if ($test$plusargs("IN_WORDS")) wait (`FAULT_A_WORDS.driving);
  if ($test$plusargs("RETRAIN_OVER")) @(ucie_second_retrain_seq::asks_after_end);
  void'($value$plusargs("UPON_DIE=%d", die_name));
  if ($value$plusargs("UPON=%s", name)) begin
    realtime since = $realtime;
    foreach (name[i]) if (name[i] == "~") name[i] = " ";
    while (!vsequencer.cfg.log[die_name].sent_since(name, since)) #(1ns);
  end
  void'($value$plusargs("WAIT_NS=%d", ns));
  #(ns * 1ns);
endtask

`define FAULT_UNTIL_WRITTEN(CLOCKS, PORT) \
  @(negedge CLOCKS.clk_chip iff \
    PORT.a_valid === 1'b1 && PORT.a_opcode === 0 && \
    PORT.a_address === target && (PORT.a_data & mask) === bits);

task automatic wait_for_write();
  string         name, field;
  int            die_name = 0;
  uvm_reg_data_t value    = 1;
  uvm_reg_data_t mask, bits;
  uvm_reg_addr_t target;
  ucie_reg_word  word;
  void'($value$plusargs("WROTE_IN=%s", name));
  if (!$value$plusargs("WROTE=%s", field)) field = name;
  void'($value$plusargs("WROTE_ON=%d", die_name));
  void'($value$plusargs("WROTE_AS=%h", value));
  word   = vsequencer.regs[0].word(name);
  target = word.get_address();
  mask   = word.insert('0, field, '1);
  bits   = word.insert('0, field, value);
  if ($test$plusargs("WROTE_ANY")) {mask, bits} = '0;
  if (die_name == 0) begin
    `FAULT_UNTIL_WRITTEN(tb.a_clocks, tb.a_reg)
  end else begin
    `FAULT_UNTIL_WRITTEN(tb.b_clocks, tb.b_reg)
  end
endtask

// Reset can cause one more edge, which moves the end by at most one bit
task automatic wait_first_pattern();
  repeat (sb_monitor::PACKET_BITS) @(posedge tb.a_link.tx_sb_clk);
endtask

// Returns once an Adapter's request on RDI changes to LinkReset or Disabled
task automatic wait_asked_down();
  fork begin
    fork
      @(vsequencer.cfg.phy_log_vif[0].rdi_request iff
        vsequencer.cfg.phy_log_vif[0].rdi_request inside
        {FdiStateLinkReset, FdiStateDisabled});
      @(vsequencer.cfg.phy_log_vif[1].rdi_request iff
        vsequencer.cfg.phy_log_vif[1].rdi_request inside
        {FdiStateLinkReset, FdiStateDisabled});
    join_any
    disable fork;
  end join
endtask

function automatic virtual link_if sender_link();
  int die_name = 0;
  void'($value$plusargs("FROM=%d", die_name));
  return vsequencer.cfg.link_cfg[die_name].link_vif;
endfunction

// Compares the opcode and the code by default, or MATCH with CARE. The editor
// flips bits as they pass, so it can only compare those ahead of the first
// flip.
task automatic get_target(
  output logic [63:0] match, output logic [63:0] care
);
  logic [15:0] code = '0;
  logic [4:0]  op   = sb_packet::OP_MSG;
  void'($value$plusargs("OP=%h", op));
  match = 64'(op);
  care  = 64'h1f;
  if ($value$plusargs("CODE=%h", code)) begin
    match = sb_packet::match_message(op, code);
    care  = sb_packet::message_bits();
  end
  void'($value$plusargs("CARE=%h", care));
  void'($value$plusargs("MATCH=%h", match));
endtask

// Flips FLIP and DATA_FLIP in the next TIMES packets, with correct parity
// unless BAD_PARITY is set
task automatic message_changes();
  virtual link_if wires [$] = '{sender_link()};
  sb_edit_t       edit  = '0;
  int             times = 1;
  get_target(edit.match, edit.care);
  void'($value$plusargs("FLIP=%h", edit.flip));
  void'($value$plusargs("DATA_FLIP=%h", edit.data_flip));
  void'($value$plusargs("TIMES=%d", times));
  if (!$test$plusargs("BAD_PARITY")) begin
    edit.flip[sb_packet::DP_BIT] = ^edit.data_flip;
    edit.flip[sb_packet::CP_BIT] = ^edit.flip[sb_packet::CP_BIT-1:0];
  end
  if ($test$plusargs("FROM_EITHER"))
    wires = '{vsequencer.cfg.link_cfg[0].link_vif, vsequencer.cfg.link_cfg[1].link_vif};
  wait_for_moment();
  repeat (times) begin
    foreach (wires[i]) wires[i].edit_packet(edit);
    while (!any_edit_made(wires)) #(1ns);
    if (!run_outcome::fault_is_in) note();

    // The other die may be sending the same message at this time
    if (wires.size() > 1) #(HALF_DATA + REST_OF_DATA);
    foreach (wires[i]) wires[i].drop_edit();
  end
endtask

function automatic bit any_edit_made(virtual link_if wires [$]);
  foreach (wires[i]) if (wires[i].sb_edits_made == wires[i].sb_edits_asked) return 1;
  return 0;
endfunction

// Adds TIMES packets that the die never sent, which are a message from SRC to
// DST or the header RAW
task automatic message_extra();
  virtual link_if wires  = sender_link();
  sb_packet       packet = new("extra");
  logic [15:0]    code   = '0;
  logic [15:0]    info   = '0;
  logic [2:0]     src    = 3'b010;
  logic [2:0]     dst    = 3'b110;
  int             times  = 1;
  void'($value$plusargs("CODE=%h", code));
  void'($value$plusargs("INFO=%h", info));
  void'($value$plusargs("SRC=%b", src));
  void'($value$plusargs("DST=%b", dst));
  void'($value$plusargs("TIMES=%d", times));
  packet.data   = '0;
  packet.header = sb_packet::vendor_message(code, info, dst);
  packet.header[sb_packet::SOURCE_BIT +: 3] = src;
  void'($value$plusargs("OP=%h", packet.header[4:0]));
  packet.fix_parity();
  void'($value$plusargs("RAW=%h", packet.header));
  do begin
    wait_for_moment();
    repeat (times) wires.sb_extra.push_back(packet.raw());
    wires.relay_packets();
    note();
    while (wires.sb_extra.size() > 0) #(1ns);
    #(HALF_DATA + REST_OF_DATA);
    wires.release_packets();
  end while ($test$plusargs("AGAIN"));
endtask

// Lane breaks without the test having requested it, so the link comes up with
// half of the Lanes
task automatic lane_breaks();
  virtual link_if wires = sender_link();
  wait_for_moment();
  wires.open_lanes(1);
  note();
endtask

// Next packet waits for HELD_NS, and later ones overtake it
task automatic message_waits();
  virtual link_if wires = sender_link();
  logic [63:0]    match, care;
  int             ns    = 0;
  void'($value$plusargs("HELD_NS=%d", ns));
  get_target(match, care);
  wait_for_moment();
  wires.hold_packets(match, care);
  wires.sb_let_pass = 1;
  while (!wires.sb_stopped) #(1ns);
  note();
  #(ns * 1ns);
  wires.release_packets();
endtask

task automatic message_lost();
  virtual link_if wires = sender_link();
  logic [63:0]    match, care;
  get_target(match, care);
  wait_for_moment();
  wires.drop_packets(match, care);
  while (wires.sb_dropped == 0) #(1ns);
  note();
endtask

// Returns while this die sends no packet, so that a change of the wires cuts
// none. The data of a packet belongs to its header.
task automatic wait_packet_end(int die);
  localparam realtime LOOK_TIME = 500ps;
  if (die == 0) while (!tb.a_to_b.u_relay.is_quiet()) #(LOOK_TIME);
  else while (!tb.b_to_a.u_relay.is_quiet()) #(LOOK_TIME);
endtask

// Every packet of the die FROM arrives HELD_NS later than it was sent, for
// FOR_NS and then until the die has sent none for HELD_NS
task automatic sideband_late();
  virtual link_if wires = sender_link();
  int             held     = 0;
  int             ns       = 0;
  int             die_name = 0;
  realtime        since;
  void'($value$plusargs("HELD_NS=%d", held));
  void'($value$plusargs("FOR_NS=%d", ns));
  void'($value$plusargs("FROM=%d", die_name));
  wait_for_moment();
  wait_packet_end(die_name);
  wires.sb_late_ns = held;
  note();
  #(ns * 1ns);

  // Packet that is still on its way must not meet the next one
  since = $realtime;
  while ($realtime - since < held * 1ns) begin
    #(1ns);
    if (wires.tx_sb_clk !== 1'b0) since = $realtime;
  end
  wires.sb_late_ns = 0;
endtask

// After SKIP reads of WORD, or of any word with ANY_WORD, the next COUNT reads
// return READS_AS in FIELD on the die OF_DIE. With DENIED they are refused.
`define FAULT_FIELD_LIES(CLOCKS, PORT, TARGET) \
  while (count > 0) begin \
    @(negedge CLOCKS.clk_chip); \
    if (PORT.a_valid === 1'b1) address = PORT.a_address; \
    if (PORT.d_valid !== 1'b1 || PORT.d_opcode !== 3'd1 || \
        !any && address != target) continue; \
    if (skip > 0) begin skip--; next_cycle(); continue; end \
    held_data = (PORT.d_data & ~mask) | bits; \
    if (denied) force TARGET``_denied = 1'b1; \
    else force TARGET``_data = held_data; \
    if (!run_outcome::fault_is_in) note(); \
    @(posedge CLOCKS.clk_chip); \
    #(1ps); \
    release TARGET``_data; \
    release TARGET``_denied; \
    count--; \
  end

task automatic field_lies();
  string         name, field;
  int            count    = 1;
  int            skip     = 0;
  int            die_name = 0;
  uvm_reg_data_t value    = '0;
  uvm_reg_data_t mask, bits;
  uvm_reg_addr_t address, target;
  ucie_reg_word word;
  bit           any    = $test$plusargs("ANY_WORD") != 0;
  bit           denied = $test$plusargs("DENIED") != 0;
  if (!$value$plusargs("WORD=%s", name)) name = "mailbox_trigger";
  if (!$value$plusargs("FIELD=%s", field)) field = name;
  void'($value$plusargs("READS_AS=%h", value));
  void'($value$plusargs("COUNT=%d", count));
  void'($value$plusargs("SKIP=%d", skip));
  void'($value$plusargs("OF_DIE=%d", die_name));
  word   = vsequencer.regs[0].word(name);
  target = word.get_address();
  mask   = word.insert('0, field, '1);
  bits   = word.insert('0, field, value);
  wait_for_moment();
  if (die_name == 0) begin
    `FAULT_FIELD_LIES(tb.a_clocks, tb.a_reg,
                tb.dut_a.u_die.reg_0_d_bits)
  end else begin
    `FAULT_FIELD_LIES(tb.b_clocks, tb.b_reg,
                tb.dut_b.u_die.reg_0_d_bits)
  end
endtask

// After SKIP writes of WORD the next COUNT writes have WRITES in FIELD, or in
// the whole word with ALL_FIELDS, on both dies. With ON_ONE_DIE only the die
// that writes first is concerned.
uvm_reg_data_t held_write [2];
`define FAULT_WRITE_CHANGES(I, CLOCKS, PORT) \
  for (int seen = 0; seen < skip + count; seen++) begin \
    @(negedge CLOCKS.clk_chip iff \
      PORT.a_valid === 1'b1 && PORT.a_opcode === 0 && \
      PORT.a_address === target); \
    if (seen >= skip) begin \
      held_write[I] = (PORT.a_data & ~mask) | bits; \
      force PORT.a_data = held_write[I]; \
      if (!run_outcome::fault_is_in) note(); \
    end \
    while (PORT.a_ready !== 1'b1) @(negedge CLOCKS.clk_chip); \
    @(posedge CLOCKS.clk_chip); \
    #(1ps); \
    release PORT.a_data; \
  end

task automatic write_changes();
  string         name, field;
  int            count = 1;
  int            skip  = 0;
  uvm_reg_data_t value = '0;
  uvm_reg_data_t mask, bits;
  uvm_reg_addr_t target;
  ucie_reg_word  word;
  void'($value$plusargs("WORD=%s", name));
  if (!$value$plusargs("FIELD=%s", field)) field = name;
  void'($value$plusargs("WRITES=%h", value));
  void'($value$plusargs("COUNT=%d", count));
  void'($value$plusargs("SKIP=%d", skip));
  word   = vsequencer.regs[0].word(name);
  target = word.get_address();
  mask   = word.insert('0, field, '1);
  bits   = word.insert('0, field, value);
  if ($test$plusargs("ALL_FIELDS")) mask = '1;
  wait_for_moment();
  fork begin
    fork
      begin `FAULT_WRITE_CHANGES(0, tb.a_clocks, tb.a_reg) end
      begin `FAULT_WRITE_CHANGES(1, tb.b_clocks, tb.b_reg) end
    join_any
    if (!$test$plusargs("ON_ONE_DIE")) wait fork;
    disable fork;
  end join
endtask

// Whenever RDI of the die OF_DIE is in HIDES, its FDI shows SHOWS after a delay
// of BEHIND_NS. With NOT_ASKED its Protocol Layer sends no request, and with
// NEVER_UP only a link that wasn't active before counts.
`define FAULT_STATE_HIDDEN(DIE, WHO) \
  forever begin \
    while (vsequencer.cfg.phy_log_vif[WHO].rdi_state !== hides) begin \
      if (vsequencer.cfg.phy_log_vif[WHO].rdi_state === FdiStateActive) was_up = 1; \
      if (vsequencer.cfg.phy_log_vif[WHO].rdi_state === FdiStateReset) was_up = 0; \
      #(1ns); \
    end \
    if (never_up && was_up) begin \
      while (vsequencer.cfg.phy_log_vif[WHO].rdi_state === hides) #(1ns); \
      continue; \
    end \
    if (not_asked) force DIE.ucieDigital_d2dAdapter.io_fdi_lpStateReq = '0; \
    #(behind * 1ns); \
    force DIE.ucieDigital_d2dAdapter.io_fdi_plStateSts = held_pins[3:0]; \
    if (!run_outcome::fault_is_in) note(); \
    while (vsequencer.cfg.phy_log_vif[WHO].rdi_state === hides) #(1ns); \
    #(HIDDEN_AFTER); \
    release DIE.ucieDigital_d2dAdapter.io_fdi_lpStateReq; \
    release DIE.ucieDigital_d2dAdapter.io_fdi_plStateSts; \
  end

task automatic state_hidden();
  // Adapter follows RDI with a delay of a few clocks
  localparam realtime HIDDEN_AFTER = 50ns;
  logic [3:0]         hides        = '0;
  int                 die_name     = 0;
  int                 behind       = 0;
  bit                 was_up;
  bit                 not_asked    = $test$plusargs("NOT_ASKED") != 0;
  bit                 never_up     = $test$plusargs("NEVER_UP") != 0;
  void'($value$plusargs("BEHIND_NS=%d", behind));
  void'($value$plusargs("HIDES=%h", hides));
  void'($value$plusargs("SHOWS=%h", held_pins));
  void'($value$plusargs("OF_DIE=%d", die_name));
  wait_for_moment();
  if (die_name == 0) begin
    `FAULT_STATE_HIDDEN(tb.dut_a.u_die.ucie.controller, 0)
  end else begin
    `FAULT_STATE_HIDDEN(tb.dut_b.u_die.ucie.controller, 1)
  end
endtask

// Die A sends one clock and its inverse where two phases are requested
task automatic one_phase();
  wait_for_moment();
  force tb.a_link.rx_clk_n = ~tb.a_link.rx_clk_p;
  note();
endtask

// Die A's clock stops for FOR_NS when software changes its phase
task automatic move_too_long();
  localparam int STOPPED_UI = 12;
  int ns = 0;
  void'($value$plusargs("FOR_NS=%d", ns));
  wait_for_moment();
  while ($realtime - t_clock < STOPPED_UI * UI) #(1ns);
  force tb.a_link.tx_clk_p = 1'b0;
  force tb.a_link.tx_clk_n = 1'b1;
  note();
  #(ns * 1ns);
  @(negedge tb.a_clocks.clk_chip);
  release tb.a_link.tx_clk_p;
  release tb.a_link.tx_clk_n;
endtask

// Track has the wrong level at every clock edge through one whole pattern
localparam string TRACK_ENDS = "RECAL.track pattern done req";
logic wrong_track = 1'b0;
always @(tb.a_link.rx_clk_p)
  wrong_track <= #(UI / 2) tb.a_link.rx_clk_p;

task automatic track_inverted();
  realtime since;
  wait_state(LtsmStateActive);

  // Wires' delayed copy of Track would reach the forced signal as well
  tb.a_link.skip_track = 1'b1;
  @(posedge tb.a_link.tx_track);
  force tb.a_link.rx_track = wrong_track;
  note();
  since = $realtime;
  while (!vsequencer.cfg.log[0].sent_since(TRACK_ENDS, since) &&
         !vsequencer.cfg.log[1].sent_since(TRACK_ENDS, since)) #(1ns);
  release tb.a_link.rx_track;
  tb.a_link.rx_track   = tb.a_link.tx_track;
  tb.a_link.skip_track = 1'b0;
endtask

// Die A accepts words from its own side only for a tenth of the time
task automatic words_slowed();
  localparam realtime SHUT = 1800ns;
  localparam realtime OPEN = 200ns;
  wait_for_moment();
  forever begin
    // If valid stayed high, the PHY would take the same word again and again
    force `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandTx_ready = 1'b0;
    force `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandTx_valid = 1'b0;
    if (!run_outcome::fault_is_in) note();
    #(SHUT);
    release `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandTx_ready;
    release `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandTx_valid;
    #(OPEN);
  end
endtask

// Packets that a test inserts on the wires of die B, such as a Stall, never
// leave the relay
task automatic extra_lost();
  wait_for_moment();
  forever begin
    wait (tb.b_link.sb_extra.size() > 0);
    tb.b_link.sb_extra.delete();
    if (!run_outcome::fault_is_in) note();
  end
endtask

// Die A accepts no more words from its own side
task automatic words_refused();
  wait_for_moment();
  force `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandTx_ready = 1'b0;
  note();
endtask

// Enable of die A falls and rises again in the same time step
task automatic enable_pulses();
  wait_for_moment();
  force `FAULT_A_CONTROLLER.ucieDigital_logicalPhy
    .io_analog_phy_lanes_mbTxClkEn = 1'b0;
  note();
  #0;
  release `FAULT_A_CONTROLLER.ucieDigital_logicalPhy
    .io_analog_phy_lanes_mbTxClkEn;
endtask

// PHY of die A withdraws its request for the clocks of the Adapter before
// the acknowledge. The request falls between the two edges that follow its
// rise, and the acknowledge needs one more edge after its synchronizer.
task automatic request_given_up();
  @(posedge `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.io_rdi_plClkReq);
  @(posedge `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.clock);
  @(negedge `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.clock);
  force `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.io_rdi_plClkReq = 1'b0;
  note();
  repeat (2) @(negedge `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.clock);
  release `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.io_rdi_plClkReq;
endtask

// Die OF_DIE shows SHOWS on one of its outputs for FOR_NS, and with AGAIN
// each time the condition occurs
`define FAULT_PIN_SHOWS(DIE) \
  case (pin) \
    "ltsm": force DIE.ucieDigital_logicalPhy.io_status_currentState \
              = held_pins; \
    "rdi":  force DIE.ucieDigital_logicalPhy.io_rdi_plStateSts \
              = held_pins[3:0]; \
    "link": force DIE.ucieDigital_logicalPhy.io_rdi_plInbandPres \
              = held_pins[0]; \
    "fdi":  force DIE.ucieDigital_d2dAdapter.io_fdi_plStateSts \
              = held_pins[3:0]; \
    "ask":  force DIE.ucieDigital_d2dAdapter.io_fdi_lpStateReq \
              = held_pins[3:0]; \
    "trains": force DIE.ucieDigital_logicalPhy.io_rdi_plPhyInRecenter \
              = held_pins[0]; \
    "wake_ack": force DIE.ucieDigital_logicalPhy.io_rdi_plWakeAck \
                  = held_pins[0]; \
    "clk_ack":  force DIE.ucieDigital_logicalPhy.io_rdi_lpClkAck \
                  = held_pins[0]; \
    "clk_req":  force DIE.ucieDigital_logicalPhy.io_rdi_plClkReq \
                  = held_pins[0]; \
    "train_error": force DIE.ucieDigital_logicalPhy.io_rdi_plTrainError \
                     = held_pins[0]; \
    "cfg_valid": force DIE.ucieDigital_logicalPhy.io_rdi_plCfgVld \
                   = held_pins[0]; \
    "link_event": force DIE.auto_int_out_0 = held_pins[0]; \
    "training_bit": \
      force DIE.ucieDigital_regBridge.io_regs_linkToRegs_linkTraining \
        = held_pins[0]; \
    "protocol": force DIE.ucieDigital_d2dAdapter.io_fdi_plProtocol \
                  = held_pins[3:0]; \
    "rx_req":   force DIE.ucieDigital_d2dAdapter.io_fdi_plRxActiveReq \
                  = held_pins[0]; \
    "rx_sts":   force DIE.ucieDigital_d2dAdapter.io_fdi_lpRxActiveSts \
                  = held_pins[0]; \
    default: `uvm_fatal("planted_fault", {"no pins are called ", pin}) \
  endcase \
  note(); \
  #(ns * 1ns); \
  release DIE.ucieDigital_logicalPhy.io_status_currentState; \
  release DIE.ucieDigital_logicalPhy.io_rdi_plStateSts; \
  release DIE.ucieDigital_logicalPhy.io_rdi_plInbandPres; \
  release DIE.ucieDigital_logicalPhy.io_rdi_plPhyInRecenter; \
  release DIE.ucieDigital_logicalPhy.io_rdi_plWakeAck; \
  release DIE.ucieDigital_logicalPhy.io_rdi_lpClkAck; \
  release DIE.ucieDigital_logicalPhy.io_rdi_plClkReq; \
  release DIE.ucieDigital_logicalPhy.io_rdi_plCfgVld; \
  release DIE.ucieDigital_logicalPhy.io_rdi_plTrainError; \
  release DIE.auto_int_out_0; \
  release DIE.ucieDigital_regBridge.io_regs_linkToRegs_linkTraining; \
  release DIE.ucieDigital_d2dAdapter.io_fdi_plProtocol; \
  release DIE.ucieDigital_d2dAdapter.io_fdi_plRxActiveReq; \
  release DIE.ucieDigital_d2dAdapter.io_fdi_lpRxActiveSts; \
  release DIE.ucieDigital_d2dAdapter.io_fdi_lpStateReq; \
  release DIE.ucieDigital_d2dAdapter.io_fdi_plStateSts;

task automatic pins_show();
  string pin;
  int    ns       = 0;
  int    die_name = 0;
  void'($value$plusargs("PIN=%s", pin));
  void'($value$plusargs("SHOWS=%h", held_pins));
  void'($value$plusargs("FOR_NS=%d", ns));
  void'($value$plusargs("OF_DIE=%d", die_name));
  do begin
    wait_for_moment();

    // Ensures that a pulse shorter than the clock always includes one rising
    // edge
    if ($test$plusargs("ON_CLOCK"))
      @(negedge vsequencer.cfg.phy_log_vif[die_name].clock);
    if (die_name == 0) begin
      `FAULT_PIN_SHOWS(tb.dut_a.u_die.ucie.controller)
    end else begin
      `FAULT_PIN_SHOWS(tb.dut_b.u_die.ucie.controller)
    end
  end while ($test$plusargs("AGAIN"));
endtask

// Adapter of die B sends its PHY one more request for Active
logic [31:0] held_part;
task automatic asks_twice();
  localparam logic [15:0] ASK   = 16'h0301;

  // Keeps the additional request out of a packet that the Adapter itself sends
  localparam int QUIET  = 8;
  sb_packet      packet = new("again");
  int            quiet;
  packet.header = sb_packet::vendor_message(ASK, '0, 3'b101);
  packet.header[sb_packet::SOURCE_BIT +: 3] = 3'b001;
  packet.fix_parity();
  wait_for_moment();
  while (quiet < QUIET) begin
    @(negedge tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy.clock);
    quiet = tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy
              .io_rdi_lpCfgVld === 1'b0 ? quiet + 1 : 0;
  end
  for (int i = 0; i < 2; i++) begin
    @(negedge tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy.clock);
    held_part = packet.header[32 * i +: 32];
    force tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy
      .io_rdi_lpCfg = held_part;
    force tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy
      .io_rdi_lpCfgVld = 1'b1;
  end
  @(negedge tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy.clock);
  release tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy
    .io_rdi_lpCfg;
  release tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy
    .io_rdi_lpCfgVld;
  note();
endtask

// TIMES pulses on the sideband clock that both dies send, one every 5 us
task automatic sideband_moves();
  int times = 1;
  void'($value$plusargs("TIMES=%d", times));
  wait_for_moment();
  repeat (times) begin
    force tb.a_link.tx_sb_clk = 1'b1;
    force tb.b_link.tx_sb_clk = 1'b1;
    if (!run_outcome::fault_is_in) note();
    #(1ns);
    release tb.a_link.tx_sb_clk;
    release tb.b_link.tx_sb_clk;
    #(5us);
  end
endtask

// Neither die can send on the sideband for FOR_NS, or with ONLY_DIE one of them
// can't
task automatic sideband_dead();
  int ns       = 0;
  int die_name = NUM_DIES;
  void'($value$plusargs("ONLY_DIE=%d", die_name));
  void'($value$plusargs("FOR_NS=%d", ns));
  wait_for_moment();
  fork
    if (die_name != 1) begin
      wait_packet_end(0);
      force tb.a_link.tx_sb_clk = 1'b0;
    end
    if (die_name != 0) begin
      wait_packet_end(1);
      force tb.b_link.tx_sb_clk = 1'b0;
    end
  join
  note();
  #(ns * 1ns);
  release tb.a_link.tx_sb_clk;
  release tb.b_link.tx_sb_clk;
endtask

// Message LOST from the die LOST_FROM is lost, and the message CODE is sent
// from the die FROM. With IN_PLACE it is sent once LOST was removed, and
// otherwise without waiting for it. AFTER_NS delays it. With THEN_B_SILENT die
// B sends nothing more.
task automatic message_swapped();
  virtual link_if wires = sender_link();
  localparam realtime MESSAGE_TIME = 200ns;
  virtual link_if     remote_link_vif;
  sb_packet           packet       = new("swapped");
  logic [15:0]        code         = '0;
  logic [15:0]        lost         = '0;
  int                 die_name     = 0;
  int unsigned        dropped;
  int                 after        = 0;
  void'($value$plusargs("CODE=%h", code));
  void'($value$plusargs("LOST=%h", lost));
  void'($value$plusargs("AFTER_NS=%d", after));
  void'($value$plusargs("LOST_FROM=%d", die_name));
  remote_link_vif = vsequencer.cfg.link_cfg[die_name].link_vif;
  dropped         = remote_link_vif.sb_dropped;
  packet.data     = '0;
  packet.header   = sb_packet::vendor_message(code, '0, 3'b110);
  packet.header[sb_packet::SOURCE_BIT +: 3] = 3'b010;
  packet.fix_parity();
  wait_for_moment();
  remote_link_vif.drop_packets(sb_packet::match_message(sb_packet::OP_MSG, lost),
                    sb_packet::message_bits());
  if ($test$plusargs("IN_PLACE"))
    while (remote_link_vif.sb_dropped == dropped) #(1ns);
  #(after * 1ns);
  wires.relay_packets();
  wires.sb_extra.push_back(packet.raw());
  note();
  if ($test$plusargs("THEN_B_SILENT")) begin
    while (wires.sb_extra.size() > 0) #(1ns);
    #(MESSAGE_TIME);
    force tb.b_link.tx_sb_clk = 1'b0;
  end
endtask

// Registers of die A don't answer its software for FOR_NS
task automatic registers_wait();
  int ns = 0;
  void'($value$plusargs("FOR_NS=%d", ns));
  wait_for_moment();
  @(negedge tb.a_clocks.clk_chip iff tb.a_reg.d_valid !== 1'b1);
  force tb.dut_a.u_die.reg_0_d_valid = 1'b0;
  force tb.dut_a.u_die.reg_0_d_ready = 1'b0;
  note();
  #(ns * 1ns);
  @(negedge tb.a_clocks.clk_chip);
  release tb.dut_a.u_die.reg_0_d_valid;
  release tb.dut_a.u_die.reg_0_d_ready;
endtask

// Die A stops delivering the words that arrive
task automatic words_stop();
  wait_for_moment();
  force `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandRx_valid = 1'b0;
  note();
endtask
