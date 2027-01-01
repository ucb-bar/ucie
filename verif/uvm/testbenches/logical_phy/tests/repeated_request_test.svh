// Shared checkers require one pending state request and one response to it.
// Here each further request, and its response, may be reported once
class repeated_request_catcher extends uvm_report_catcher;
  int unsigned requests_allowed;
  int unsigned answers_allowed;

  `uvm_object_utils(repeated_request_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    if (get_severity() != UVM_ERROR) return THROW;
    if (get_id() == "sideband_link_one_link_request_open" && requests_allowed > 0 &&
        is_about("SidebandDirectionFromRemote expected no open request*Req.Active*"))
      requests_allowed--;
    else if (get_id() == "sideband_link_response_has_request" &&
             answers_allowed > 0 && is_about("SidebandDirectionToRemote*Rsp.Active*"))
      answers_allowed--;
    else return THROW;
    set_severity(UVM_INFO);
    set_id("EXCUSED");
    return THROW;
  endfunction

  local function bit is_about(string pattern);
    return uvm_is_match(pattern, get_message());
  endfunction
endclass

// Number of requests for Active that arrived before the design's first response
// was sent
class open_request_watch extends uvm_subscriber #(sideband_packet);
  local realtime ended_at[$];
  local bit has_answered;
  int unsigned most_queued_before;

  `uvm_component_utils(open_request_watch)

  covergroup answers with function sample(int unsigned requests);
    option.per_instance = 1;
    option.comment = "requests for Active before the design's first response";
    requests_queued_before: coverpoint requests {bins counts[] = {[2:4]};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    answers = new();
  endfunction

  // Request that ended while the response was already on the wire doesn't
  // count
  virtual function void write(sideband_packet t);
    int unsigned requests_queued_before;
    if (t.is_clock_pattern) return;
    if (t.message == SidebandMsgPhyRetrainRetrainStartReq) begin
      ended_at.delete();
      has_answered = 0;
    end
    if (t.direction == SidebandDirectionFromRemote && t.message == SidebandMsgLinkMgmtRdiReqActive)
      ended_at.push_back($realtime);
    if (t.direction != SidebandDirectionToRemote || t.message != SidebandMsgLinkMgmtRdiRspActive ||
        has_answered) return;
    has_answered = 1;
    foreach (ended_at[i]) requests_queued_before += 32'(ended_at[i] < t.start_time);
    answers.sample(requests_queued_before);
    if (requests_queued_before > most_queued_before) most_queued_before = requests_queued_before;
  endfunction
endclass

// Remote that requests Active more than once, while packets of the local
// Adapter precede the design's responses. The first response is valid, and the
// others may still be in transmission in Active. Such a remote violates the
// spec, which allows one pending request at a time. So this test only requires
// Active with the first response, and the next Retrain waits until the others
// are sent
class repeated_request_test extends busy_retrain_test;
  localparam int unsigned REQUESTS_LEAST = 1;
  localparam int unsigned REQUESTS_MOST = 3;

  // Reads of the local registers, so that completions of the design are pending
  localparam int unsigned READERS = 6;

  // Much longer than the responses and the completions between them take
  localparam realtime TIME_FOR_ANSWERS = 3us;

  local repeated_request_catcher catcher;
  local open_request_watch requests_open;

  `uvm_component_utils(repeated_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    requests_open = open_request_watch::type_id::create("requests_open", this);
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (requests_open.most_queued_before < 2)
      `uvm_error("simultaneous_reqs", $sformatf(
          "expected two requests before the design's response, actual %0d",
          requests_open.most_queued_before))
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(requests_open.analysis_export);
    catcher = repeated_request_catcher::type_id::create("catcher");
    uvm_report_cb::add(null, catcher);
  endfunction

  protected virtual task run_retrains();
    is_retraining = 1;
    for (int unsigned i = 0; i < READERS; i++) fork
      while (is_retraining) begin
        use_registers(env.sideband.sequencer);
        wait (env.remote.status.state != StateLinkInit);
      end
    join_none
    repeat (RETRAINS) begin
      env.remote.request_retrain();
      wait (env.remote.status.state == StateLinkInit);
      send_simultaneous_requests($urandom_range(REQUESTS_MOST, REQUESTS_LEAST));
      wait (env.remote.status.state == StateActive);
      #(TIME_FOR_ANSWERS);
    end
    is_retraining = 0;
    bring_up_link();
    exchange_data();
  endtask

  // Remote sends nothing else between them, so that the next one arrives
  // before the design's first response is sent. The regular request of the
  // remote is in addition to these
  local task send_simultaneous_requests(int unsigned requests);
    catcher.requests_allowed += requests;
    catcher.answers_allowed += requests;
    env.remote.messages.grab();
    repeat (requests) env.remote.messages.send(SidebandMsgLinkMgmtRdiReqActive);
    env.remote.messages.ungrab();
  endtask
endclass
