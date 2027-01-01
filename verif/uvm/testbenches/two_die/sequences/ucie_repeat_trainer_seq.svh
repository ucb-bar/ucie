// Sweep of the clock in which the remote tests many phases, as the spec
// defines it. It clears the errors, sends the pattern and requests the results
// repeatedly before it ends the sweep. The design ends each sweep after one
// result, so the testbench adds the other rounds in its place. The die on the
// far side has to answer each round with the errors of that round only. One
// Lane or Valid is wrong in every second round.
class ucie_repeat_trainer_seq extends ucie_basic_trainer_seq;
  localparam logic [15:0] CLEAR       = 16'h8502;
  localparam logic [15:0] CLEARED     = 16'h8a02;
  localparam logic [15:0] ASK_RESULTS = 16'h8503;
  localparam logic [15:0] RESULTS     = 16'h8a03;
  localparam logic [15:0] END_SWEEP   = 16'h8506;
  localparam logic [2:0]  PHY         = 3'b010;
  localparam logic [2:0]  FAR_PHY     = 3'b110;
  localparam int          VALID_BIT   = sb_packet::INFO_BIT + 5;
  localparam int          ALL_BIT     = sb_packet::INFO_BIT + 4;
  localparam int          ROUNDS      = 6;

  // Die's request at the start of its sweep
  localparam int      PATTERN_UI = 4096;
  localparam int      WRONG_UI   = 3;
  localparam realtime LOOK_TIME  = 1ns;
  localparam realtime LIMIT      = 20us;

  // Both directions of the sideband are needed, so the dies take turns
  local static semaphore turn = new(1);

  `uvm_object_utils(ucie_repeat_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task train(ltsm_state_e state);
    super.train(state);
    if (state == LtsmStateDataTrainCenter1) repeat_sweep(state);
  endtask

  // End of the die's own sweep waits until the other rounds are complete
  local task repeat_sweep(ltsm_state_e state);
    virtual link_if link_vif = cfg.link_cfg[log.die_index].link_vif;
    test_result_t   result;
    if (log.taken_down) return;
    turn.get();
    link_vif.hold_packets(
      sb_packet::match_message(sb_packet::OP_MSG, END_SWEEP),
      sb_packet::message_bits());
    own_job = TrainingJobEyeSweep;
    fork
      point_test(state, ClockPhaseCenter, result);
      begin
        bit held;
        wait_for_hold(link_vif, held);
        for (int i = 0; i < ROUNDS && held; i++) add_round(link_vif, i);
        link_vif.release_packets();
      end
    join
    own_job = TrainingJobPointTest;
    turn.put();
    if (result.valid && (result.lanes & data_and_valid()) != data_and_valid())
      `uvm_error("repeat_own", $sformatf(
        "expected Lanes 0x%0h to pass in the die's own round, actual 0x%0h",
        data_and_valid(), result.lanes))
  endtask

  local task wait_for_hold(virtual link_if link_vif, output bit held);
    realtime start = $realtime;
    while (!link_vif.sb_stopped && $realtime - start < LIMIT) #(LOOK_TIME);
    held = link_vif.sb_stopped;
    if (!held)
      `uvm_error("repeat_case", "the die never ended its sweep")
  endtask

  local task add_round(virtual link_if link_vif, int index);
    bit [RESULT_LANES-1:0] group = data_and_valid();
    bit [RESULT_LANES-1:0] wrong = '0;
    sb_raw_t               answer;
    bit                    passes;
    if (index % 2 != 0)
      do wrong = 1 << $urandom_range(RESULT_LANES - 1);
      while ((wrong & group) == 0);
    ask(link_vif, CLEAR, CLEARED, sb_packet::OP_MSG, answer, passes);
    if (!passes) return;
    send_round(link_vif, wrong);
    ask(link_vif, ASK_RESULTS, RESULTS, sb_packet::OP_MSG_DATA, answer, passes);
    if (passes) check_round(answer, group, wrong, index);
  endtask

  // Die never sent this request, so its answer is removed
  local task ask(
    virtual link_if link_vif, logic [15:0] code, logic [15:0] answer_code,
    logic [4:0] op, output sb_raw_t answer, output bit passes
  );
    virtual link_if return_link_vif = cfg.link_cfg[1 - log.die_index].link_vif;
    sb_packet       packet          = sb_packet::type_id::create("packet");
    realtime        start           = $realtime;
    packet.header = sb_packet::vendor_message(code, 0, FAR_PHY);
    packet.header[sb_packet::SOURCE_BIT +: 3] = PHY;
    packet.data   = '0;
    packet.fix_parity();
    return_link_vif.drop_packets(sb_packet::match_message(op, answer_code),
                      sb_packet::message_bits());
    link_vif.sb_extra.push_back(packet.raw());
    while (return_link_vif.sb_dropped == 0 && $realtime - start < LIMIT) #(LOOK_TIME);
    passes = return_link_vif.sb_dropped != 0;
    answer = return_link_vif.sb_dropped_last;
    return_link_vif.release_packets();
    if (!passes)
      `uvm_error("repeat_no_answer", $sformatf(
        "expected the remote to answer 0x%0h with 0x%0h in another round of a sweep",
        code, answer_code))
  endtask

  local task send_round(virtual link_if link_vif,
                        bit [RESULT_LANES-1:0] wrong);
    realtime       ui      = link_ui();
    int unsigned   sent    = link_vif.patterns_sent;
    test_request_t request = '0;
    request.burst           = PATTERN_UI;
    request.iterations      = 1;
    link_vif.cut_in_pattern = 1;
    link_vif.send_pattern('{
      request: request,
      ui:      ui,
      lanes:     data_and_valid(),
      gated:     0,
      postamble: burst_settings::POSTAMBLE_UI,
      high:      0,
      extra:     0,
      lead_in:   1,
      alone:     1});
    #(PATTERN_UI / 2 * ui);
    link_vif.noise       = wrong[UCIE_LANES-1:0];
    link_vif.noise_valid = wrong == VALID_ONLY;
    #(WRONG_UI * ui);
    link_vif.noise       = '0;
    link_vif.noise_valid = 0;
    while (link_vif.patterns_sent == sent) #(LOOK_TIME);
  endtask

  local function void check_round(
    sb_raw_t answer, bit [RESULT_LANES-1:0] group,
    bit [RESULT_LANES-1:0] wrong, int index
  );
    bit [RESULT_LANES-1:0] actual_lanes = '0;
    bit                    all_pass     = answer.header[ALL_BIT];
    actual_lanes[UCIE_LANES-1:0] = answer.data[UCIE_LANES-1:0];
    if (answer.header[VALID_BIT]) actual_lanes |= VALID_ONLY;
    `uvm_info("repeated_repair", $sformatf(
      "round %0d with Lanes 0x%0h wrong, Lanes 0x%0h pass, together %b", index,
      wrong, actual_lanes, all_pass), UVM_LOW)
    if ((actual_lanes & group) != (group & ~wrong))
      `uvm_error("repeat_result", $sformatf(
        "expected Lanes 0x%0h to pass in round %0d of the sweep, actual 0x%0h",
        group & ~wrong, index, actual_lanes & group))
  endfunction
endclass
