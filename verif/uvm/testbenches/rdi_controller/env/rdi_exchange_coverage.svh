// Covers the messages of both PHYs, the RDI state at each arrival, and how the
// requests of the block end
class rdi_exchange_coverage extends uvm_component;
  uvm_analysis_imp_event #(layer_event, rdi_exchange_coverage) event_imp;
  uvm_analysis_imp_message #(sideband_packet, rdi_exchange_coverage)
      message_imp;

  typedef enum int {
    EndingAnswered, EndingAnsweredAfterStall, EndingAnsweredAfterSameRequest,
    EndingAnsweredAfterOtherRequest, EndingLostWithLink
  } ending_e;

  typedef struct {
    bit was_stalled;
    bit met_same_request;
    bit met_other_request;
  } open_request_s;

  local logic [3:0] status;
  local open_request_s open[sideband_msg_e];

  `uvm_component_utils(rdi_exchange_coverage)

  covergroup messages with function sample(
      sideband_msg_e sent, sideband_direction_e sender);
    option.per_instance = 1;
    option.comment = "LinkMgmt.RDI messages of either die";
    message: coverpoint sent {
      bins requests[] = {
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqLinkError,
        SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqDisable};
      bins responses[] = {
        SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspPmnak,
        SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspLinkError,
        SidebandMsgLinkMgmtRdiRspRetrain, SidebandMsgLinkMgmtRdiRspDisable};
    }
    direction: coverpoint sender;
    message_by_direction: cross message, direction;
  endgroup

  // Die sends these only while its own RDI is up. This die may already have
  // left that state or not have reached it yet
  covergroup arrivals with function sample(
      sideband_msg_e asked, logic [3:0] shown);
    option.per_instance = 1;
    option.comment = "RDI-MSG-02, requests of the remote in every state";
    request: coverpoint asked {
      bins requests[] = {
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqLinkError,
        SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqDisable};
    }
    status: coverpoint shown {
      bins states[] = {StatusReset, StatusActive, StatusActivePmnak,
                       StatusRetrain, StatusLinkReset, StatusDisabled,
                       StatusLinkError};
    }
    request_by_status: cross request, status;
  endgroup

  covergroup endings with function sample(
      sideband_msg_e asked, ending_e way);
    option.per_instance = 1;
    option.comment = "how the block's own requests end";
    request: coverpoint asked {
      bins requests[] = {
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqLinkError,
        SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqDisable};
    }
    ending: coverpoint way;
    ending_by_request: cross request, ending;
  endgroup

  covergroup refusals with function sample(sideband_msg_e refused);
    option.per_instance = 1;
    option.comment = "Responses without an open request";
    message: coverpoint refused {
      bins answers[] = {SidebandMsgLinkMgmtRdiRspPmnak, SidebandMsgLinkMgmtRdiRspL1,
                        SidebandMsgLinkMgmtRdiRspL2, SidebandMsgLinkMgmtRdiRspLinkError};
    }
  endgroup

  // All ones means Stall in the Adapter's request for Active and has no meaning
  // here
  covergroup reserved_infos with function sample(
      sideband_msg_e asked, bit [15:0] info);
    option.per_instance = 1;
    option.comment = "MsgInfo is reserved in the PHY's requests";
    request: coverpoint asked {
      bins requests[] = {
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqLinkError,
        SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqDisable};
    }
    value: coverpoint info {
      bins zero = {0};
      bins all_ones = {16'hFFFF};
      bins others = {[1:16'hFFFE]};
    }
    request_by_value: cross request, value;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    message_imp = new("message_imp", this);
    messages = new();
    arrivals = new();
    endings = new();
    refusals = new();
    reserved_infos = new();
  endfunction

  virtual function void write_event(layer_event item);
    status = item.now.pl_state_sts;
    if (item.kind == LayerEventResetStarted) begin
      lose_requests(1);
    end
  endfunction

  virtual function void write_message(sideband_packet packet);
    if (packet.was_refused) begin
      refusals.sample(packet.message);
      return;
    end
    if (packet.has_undefined_info()) return;
    messages.sample(packet.message, packet.direction);
    if (sideband_message_table::get().is_link_management_request(
            packet.message)) note_request(packet);
    else if (packet.direction == SidebandDirectionFromRemote) note_answer(packet);
  endfunction

  local function void note_request(sideband_packet packet);
    if (packet.message == SidebandMsgLinkMgmtRdiReqLinkError) lose_requests();
    if (packet.direction == SidebandDirectionToRemote) begin
      // Request that is repeated after a Stall is still the same request
      if (!open.exists(packet.message)) open[packet.message] = '{default: 0};
      return;
    end
    arrivals.sample(packet.message, status);
    reserved_infos.sample(packet.message, packet.info_seen());
    foreach (open[request])
      if (request == packet.message) open[request].met_same_request = 1;
      else open[request].met_other_request = 1;
  endfunction

  local function void note_answer(sideband_packet packet);
    sideband_msg_e answered = SidebandMsgUndefined;
    foreach (open[request])
      if (sideband_message_table::get().answers(packet.message, request))
        answered = request;
    if (answered == SidebandMsgUndefined) return;
    if (packet.is_stall()) begin
      open[answered].was_stalled = 1;
      return;
    end
    endings.sample(answered, ending_of(open[answered]));
    open.delete(answered);
  endfunction

  local function ending_e ending_of(open_request_s request);
    if (request.was_stalled) return EndingAnsweredAfterStall;
    if (request.met_same_request) return EndingAnsweredAfterSameRequest;
    if (request.met_other_request) return EndingAnsweredAfterOtherRequest;
    return EndingAnswered;
  endfunction

  // LinkError ends every request except the one for LinkError. A reset ends
  // that one too
  local function void lose_requests(bit is_reset = 0);
    open_request_s kept[sideband_msg_e];
    foreach (open[request])
      if (request == SidebandMsgLinkMgmtRdiReqLinkError && !is_reset)
        kept[request] = open[request];
      else endings.sample(request, EndingLostWithLink);
    open = kept;
  endfunction
endclass
