// Each neighbor of the Adapter sends requests, without other traffic. If a test
// chooses the request, that one is sent a few times
class adapter_requests_sequence extends adapter_base_sequence;
  typedef enum int {RequestSoftwareRetrain, RequestSoftwareLinkReset,
                RequestRemotePowerManagement, RequestRemoteParityFeature,
                RequestRemoteLeavesInRetrain,
                RequestProtocolRaisesLinkError, RequestPhySpoilsWord} request_e;

  rand request_e request;

  localparam int unsigned ROUNDS = 3;

  // Clocks of the Retrain that may have passed as the remote sends its request
  localparam int unsigned HEAD_START_MOST = 120;

  `uvm_object_utils(adapter_requests_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    request_e requests[$];
    if (request.rand_mode()) begin
      request_e each = each.first();
      repeat (each.num()) begin
        requests.push_back(each);
        each = each.next();
      end
      requests.shuffle();
    end else repeat (ROUNDS) requests.push_back(request);
    foreach (requests[i]) begin
      request = requests[i];
      `uvm_info("request", request.name(), UVM_LOW)
      settle();
      case (request)
        RequestSoftwareRetrain:   act_as_software(AdapterRegisterOperationRetrain);
        RequestSoftwareLinkReset: begin
          if ($urandom_range(1)) take_link_down();
          act_as_software(AdapterRegisterOperationLinkReset);
        end
        RequestRemotePowerManagement:       ask($urandom_range(1) ?
                                     SidebandMsgLinkMgmtAdapter0ReqL1 :
                                     SidebandMsgLinkMgmtAdapter0ReqL2);
        RequestRemoteParityFeature:     ask(SidebandMsgParityFeatureReq);
        RequestRemoteLeavesInRetrain:   leave_in_retrain();
        RequestProtocolRaisesLinkError: raise_link_error();
        default:                        spoil_word();
      endcase
    end
    settle();
  endtask

  // Checkers judge whether an answer arrives
  local task ask(sideband_msg_e message);
    sideband_message_sequence question =
        sideband_message_sequence::type_id::create("question");
    question.message = message;
    question.waits_for_response = 0;
    question.start(p_sequencer.remote_sequencer, this);
  endtask

  // "[Active, Retrain, L1, L2]" all lead to LinkReset and Disabled if the
  // remote requests it
  local task leave_in_retrain();
    fork
      command_phy(StatusRetrain);
      begin
        p_sequencer.rdi_sequencer.link.wait_for_status(StatusRetrain);
        #($urandom_range(HEAD_START_MOST) * 1ns);
        if (!p_sequencer.partner.request_exit($urandom_range(1)
                ? sideband_adapter_partner::ExitToLinkReset
                : sideband_adapter_partner::ExitToDisabled))
          `uvm_error("RequestNone", "expected a request of the remote, actual none")
      end
    join
    #QUIET_TIME;
  endtask

  // PHY retrains on its own after it
  local task spoil_word();
    layer_spoiled_burst_sequence burst =
        layer_spoiled_burst_sequence::type_id::create("burst");
    if (!burst.randomize()) `uvm_fatal("randomize", "spoiled burst")
    burst.start(p_sequencer.rdi_sequencer, this);
  endtask
endclass
