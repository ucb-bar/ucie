// The remote requests a power management state or the parity feature, and the
// link retrains at about the same time. The answer still has to be sent, and at
// once to a request for power management that arrives with the link in Retrain
class adapter_refusal_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;

  // Within a clock of each other, or within the time that the refusal of a PM
  // request may take
  localparam int unsigned CLOSE_MOST = 20;
  localparam int unsigned FAR_MOST = 2000;
  localparam int unsigned IN_RETRAIN_PERCENT = 40;

  `uvm_object_utils(adapter_refusal_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      bit asks_first = $urandom_range(1);
      time gap = $urandom_range($urandom_range(1) ? CLOSE_MOST : FAR_MOST) *
                 1ns;
      if (happens(IN_RETRAIN_PERCENT)) begin
        ask_in_retrain();
        continue;
      end
      fork
        begin
          if (!asks_first) #(gap);
          ask();
        end
        begin
          if (asks_first) #(gap);
          retrain();
        end
      join
      p_sequencer.fdi_sequencer.link.wait_for_status(StatusActive);
    end
    settle();
  endtask

  local task ask_in_retrain();
    retrain();
    #($urandom_range(CLOSE_MOST) * 1ns);
    if (p_sequencer.fdi_sequencer.link.status === StatusRetrain) ask(1);
    p_sequencer.fdi_sequencer.link.wait_for_status(StatusActive);
  endtask

  // Sequence of the request waits for the answer
  local task ask(bit wants_sleep = 0);
    sideband_message_sequence question =
        sideband_message_sequence::type_id::create("question");
    randcase
      1: question.message = SidebandMsgLinkMgmtAdapter0ReqL1;
      1: question.message = SidebandMsgLinkMgmtAdapter0ReqL2;
      32'(!wants_sleep): question.message = SidebandMsgParityFeatureReq;
    endcase
    question.start(p_sequencer.remote_sequencer, this);
  endtask

  local task retrain();
    if ($urandom_range(1)) act_as_software(AdapterRegisterOperationRetrain);
    else command_phy(StatusRetrain);

    // Leaves Active for another state if the link fails
    wait (p_sequencer.fdi_sequencer.link.status !== StatusActive);
  endtask
endclass
