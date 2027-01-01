// Design responds to a Retrain with the more severe requirement of the two
// dies
class retrain_answer_checker extends uvm_subscriber #(sideband_packet);
  message_spoiler spoiler;

  int unsigned answers_checked;

  local retrain_encoding_e needs[sideband_direction_e];
  local retrain_encoding_e answer;
  local bit has_answer;

  `uvm_component_utils(retrain_answer_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    retrain_encoding_e named = retrain_encoding_e'(t.message_info[2:0]);
    case (t.message)
      SidebandMsgPhyRetrainRetrainStartReq:  needs[t.direction] = named;
      SidebandMsgPhyRetrainRetrainStartResp:
        if (t.direction == SidebandDirectionToRemote) begin
          answer = named;
          has_answer = 1;
        end

      // Next Retrain starts with new requirements
      SidebandMsgMbTrainRxClkCalStartReq: begin
        needs.delete();
        has_answer = 0;
      end
      default: return;
    endcase

    // Response may be sent before the design's own request
    if (has_answer && needs.size() == 2) judge(answer);
  endfunction

  local function void judge(retrain_encoding_e named);
    retrain_encoding_e wanted;
    has_answer = 0;
    if (spoiler.disturbs_training) return;
    wanted = resolve_retrain(needs[SidebandDirectionToRemote], needs[SidebandDirectionFromRemote]);
    judging_log::note(get_name());
    answers_checked++;
    if (named != wanted)
      `uvm_error("retrain_resolved", $sformatf(
          "expected %s from %s and %s, actual %s", wanted.name(),
          needs[SidebandDirectionToRemote].name(), needs[SidebandDirectionFromRemote].name(),
          named.name()))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("retrain_resps", $sformatf("%0d checked", answers_checked),
              UVM_LOW)
  endfunction
endclass
