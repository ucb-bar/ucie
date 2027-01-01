// One message of the remote's training or Retrain has an undefined value in
// MsgInfo and random reserved bits. Such a message isn't valid. The design
// sends no response, reports it to software and times out. A code for a width
// that this link doesn't support ends the training immediately
class undefined_value_test extends message_fault_test;
  localparam int unsigned WIDTH_PERCENT = 60;

  // Two exchanges with the slowest responses of the remote
  localparam realtime LONGEST_END = 3us;

  typedef enum int {
    UndefinedValueNonzeroReqInfo, UndefinedValueNonzeroRespInfo, UndefinedValueRetrainEncoding,
        UndefinedValueWidthCode
  } undefined_value_e;

  // First episode uses a width code, because a random selection rarely
  // contains one
  local bit has_had_width;

  // Remaining states, so that no state repeats before all of them were used
  // once
  local training_state_e states_left[$];

  `uvm_component_utils(undefined_value_test)

  covergroup undefined_values with function sample(
      undefined_value_e kind, training_state_e state, bit [2:0] code,
      bit is_x8);
    option.per_instance = 1;
    option.comment = "SB, values that the spec doesn't define";
    what: coverpoint kind;
    in_state: coverpoint state {
      bins training[] = {[StateSbInit:StateMbTrainRepair], StatePhyRetrain};
    }
    retrain_code: coverpoint code iff (kind == UndefinedValueRetrainEncoding) {
      bins codes[] = {0, 3, 5, 6, 7};
    }
    width_code: coverpoint code iff (kind == UndefinedValueWidthCode && !is_x8) {
      bins codes[] = {[4:7]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    undefined_values = new();
  endfunction

  virtual task run_stimulus();
    forbidden_percent = 0;
    fork
      forever begin
        @(env.remote.messages.spoiler.struck);
        if (names_width(env.remote.messages.spoiler.struck_message)) fork
          judge_end();
        join_none
      end
    join_none
    super.run_stimulus();
  endtask

  // Chosen for this testbench, because the spec defines no time. No timeout is
  // involved here
  local task judge_end();
    int unsigned ended_before = env.training_ends.links_ended;
    #(LONGEST_END);
    if (env.training_ends.links_ended == ended_before)
      `uvm_error("ends_without_delay", $sformatf(
          "expected the remote in TRAINERROR %0t after a width with code 0b%b",
          LONGEST_END, spoiler.struck_info[2:0]))
  endtask

  protected virtual task run_episode();
    super.run_episode();
    if (spoiler.has_struck)
      undefined_values.sample(kind_of(spoiler.struck_message), spoiler.state,
                              spoiler.struck_info[2:0], spoiler.is_x8);
  endtask

  local function undefined_value_e kind_of(sideband_msg_e message);
    if (names_width(message)) return UndefinedValueWidthCode;
    if (message inside {SidebandMsgPhyRetrainRetrainStartReq,
                        SidebandMsgPhyRetrainRetrainStartResp})
      return UndefinedValueRetrainEncoding;
    return sideband_message_table::get().is_training_request(message) ?
           UndefinedValueNonzeroReqInfo : UndefinedValueNonzeroRespInfo;
  endfunction

  protected virtual function message_fault_e draw_fault(training_state_e state);
    return MessageFaultUndefinedValue;
  endfunction

  // LINKINIT has only messages of RDI
  protected virtual function training_state_e draw_state();
    if (!has_had_width)
      return $urandom_range(1) ? StateMbInitRepairMb : StateMbTrainRepair;
    if (states_left.size() == 0) begin
      foreach (spoiler.messages_in[state])
        if (state != StateLinkInit) states_left.push_back(state);
      states_left.shuffle();
    end
    return states_left.pop_front();
  endfunction

  protected virtual function void arm_fault(message_fault_e fault,
                                            training_state_e state);
    if (state inside {StateMbInitRepairMb, StateMbTrainRepair} &&
        (!has_had_width || happens(WIDTH_PERCENT)))
      spoiler.aim(fault, state, state == StateMbTrainRepair ?
                  SidebandMsgMbTrainRepairApplyDegradeReq :
                  SidebandMsgMbInitRepairMbApplyDegradeReq);
    else spoiler.arm(fault, state);
    has_had_width = 1;

    // Time until the end is checked in these states
    if (state inside {StateMbInitRepairMb, StateMbTrainRepair})
      spoiler.leaves_end_unanswered = 0;
  endfunction
endclass
