// Header of the remote with an opcode that the design doesn't support, in a
// training or in Active, with correct parity. The design can't determine where
// the next packet starts, so this has to end the link like wrong parity. Each
// episode sends one.
//
// In LINKINIT the remote's RDI sends messages, and none of them is modified.
// The header is sent in addition, in place of the remote's request for Active
class unknown_opcode_test extends broken_header_test;
  localparam int unsigned LINKINIT_PERCENT = 30;
  localparam logic [3:0] LINKINIT_CODE = 4;

  local int unsigned episodes_run;

  `uvm_component_utils(unknown_opcode_test)

  // All opcodes that the spec doesn't define, and those of packets that the
  // design never offers
  covergroup opcodes with function sample(bit [4:0] opcode);
    option.per_instance = 1;
    option.comment = "headers with an opcode that has no meaning here";
    sent: coverpoint opcode {
      bins unknown[] = {5'h06, 5'h07, 5'h0E, 5'h0F, [5'h13:5'h18], 5'h1A,
                        [5'h1C:5'h1F]};
    }
  endgroup

  covergroup places with function sample(training_state_e state);
    option.per_instance = 1;
    option.comment = "where a header with an unknown opcode came";
    in_state: coverpoint state {
      bins training[] = {[StateSbInit:StateMbTrainRepair], StatePhyRetrain};
      bins linkinit = {StateLinkInit};
      bins active = {StateActive};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    opcodes = new();
    places = new();
  endfunction

  virtual task run_stimulus();
    env.remote.messages.spoils_opcodes = 1;
    forbidden_percent = 0;
    super.run_stimulus();
  endtask

  protected virtual task run_episode();
    catcher.spoils_opcodes = 1;
    super.run_episode();
    episodes_run++;
    places.sample(spoiler.state);
  endtask

  protected virtual function bit hides_packets();
    return 0;
  endfunction

  protected virtual function message_fault_e draw_fault(training_state_e state);
    return MessageFaultParityError;
  endfunction

  protected virtual function training_state_e draw_state();
    return happens(LINKINIT_PERCENT) ? StateLinkInit : super.draw_state();
  endfunction

  protected virtual function void arm_fault(message_fault_e fault,
                                            training_state_e state);
    super.arm_fault(fault, state);
    if (state != StateLinkInit) return;
    spoiler.disarm();
    env.remote.rdi.holds_active_request = 1;
    fork
      break_in_linkinit();
    join_none
  endfunction

  // Without the remote's request the design can't be in Active before the
  // header
  local task break_in_linkinit();
    int unsigned ended_before;
    wait (env.remote.status.state == StateLinkInit &&
          control_vif.link_state === LINKINIT_CODE);
    ended_before = env.training_ends.links_ended;
    spoiler.note_fault(MessageFaultParityError, StateLinkInit, SidebandMsgLinkMgmtRdiReqActive);
    env.remote.messages.send_corrupted_message(SidebandMsgLinkMgmtRdiReqActive);
    fork
      begin
        fork
          wait (env.training_ends.links_ended > ended_before);
          #(LONGEST_END);
        join_any
        disable fork;
      end
    join
    if (env.training_ends.links_ended == ended_before)
      `uvm_error("ends_without_delay", $sformatf(
          "expected the remote in TRAINERROR %0t after the header in LINKINIT",
          LONGEST_END))
    env.remote.rdi.holds_active_request = 0;
  endtask

  virtual function void check_phase(uvm_phase phase);
    int unsigned headers_sent;
    super.check_phase(phase);
    foreach (env.remote.messages.unknown_opcodes[opcode]) begin
      headers_sent += env.remote.messages.unknown_opcodes[opcode];
      opcodes.sample(opcode);
    end
    if (headers_sent != episodes_run || episodes_run == 0)
      `uvm_error("opcodes_sent", $sformatf(
          "expected an unknown opcode in each of %0d episodes, actual %0d",
          episodes_run, headers_sent))
  endfunction
endclass
