// Repeated {SBINIT done req} of the remote after the design responded to the
// first one. Each side sends one, so the repetition is a fault of the remote.
// The design may log it, but the training has to continue as if the message
// hadn't arrived
class done_copy_checker extends uvm_subscriber #(sideband_packet);
  localparam logic [3:0] SBINIT_CODE = 1;

  // Log shows a packet within this time, and no following packet has ended
  // yet
  localparam realtime TIME_TO_SHOW = 50ns;

  local bit is_request_open;
  local bit has_answered;
  local realtime copies[$];
  int unsigned copies_judged;

  // Only for an injected fault
  static bit has_copy;

  local virtual control_if control_vif;

  `uvm_component_utils(done_copy_checker)

  covergroup places with function sample(logic [3:0] state);
    option.per_instance = 1;
    option.comment = "a second {SBINIT done req} after the design's response";
    our_state: coverpoint state {
      bins sbinit = {1};
      bins mbinit = {2};
      bins mbtrain = {3};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    places = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.link_state iff control_vif.link_state === SBINIT_CODE);
      is_request_open = 0;
      has_answered = 0;
      has_copy = 0;
      copies.delete();
    end
  endtask

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionToRemote) begin
      if (t.message == SidebandMsgSbInitDoneResp) note_answer();
      return;
    end
    if (t.message != SidebandMsgSbInitDoneReq || !counts_for_design(t)) return;
    if (!has_answered) begin
      is_request_open = 1;
      return;
    end
    has_copy = 1;
    copies.push_back($realtime);
    places.sample(control_vif.link_state);
    fork
      judge_log(log_bits());
    join_none
  endfunction

  local function void note_answer();
    if (copies.size() > 0)
      `uvm_error("repeated_done_req_gets_no_resp",
          "expected no second {SBINIT done resp} in this SBINIT, actual one")
    if (is_request_open) has_answered = 1;
    is_request_open = 0;
  endfunction

  local function bit [4:0] log_bits();
    return {control_vif.had_parity_error, control_vif.has_cut_packet,
            control_vif.has_full_queue, control_vif.has_invalid_route_below,
            control_vif.has_sideband_timeout};
  endfunction

  local task judge_log(bit [4:0] before_it);
    #(TIME_TO_SHOW);
    judging_log::note(get_name());
    copies_judged++;
    if (log_bits() & ~before_it)
      `uvm_error("repeated_done_req_logged_once", $sformatf(
          {"expected no new bit for parity, a cut packet, a full queue, a bad ",
           "route or a timeout, actual 0b%b after 0b%b"}, log_bits(), before_it))
  endtask

  // 1 if a report that rose at that time belongs to a repeated message. Such a
  // message has no other effect
  function bit explains(realtime risen_at);
    foreach (copies[i])
      if (risen_at inside {[copies[i] : copies[i] + TIME_TO_SHOW]}) return 1;
    return 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("repeated_done_reqs", $sformatf("%0d checked", copies_judged), UVM_LOW)
  endfunction
endclass
