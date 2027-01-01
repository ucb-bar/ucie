// Records whether the design responded to the request of
// `remote_asks_early_test`, the number of fatal packets since then, and whether
// the remote's own request for Active still has no response
class early_answer_watch extends uvm_subscriber #(sideband_packet);
  local virtual control_if control_vif;
  local bit waits_for_completion;
  local bit [4:0] tag;
  local sideband_msg_e wanted;
  bit is_answered;
  int unsigned fatal_events;
  bit is_active_open;
  realtime active_request_time;

  `uvm_component_utils(early_answer_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  function void expect_message(sideband_msg_e message);
    wanted = message;
    waits_for_completion = 0;
    is_answered = 0;
    fatal_events = 0;
  endfunction

  function void expect_completion(bit [4:0] tag);
    this.tag = tag;
    waits_for_completion = 1;
    is_answered = 0;
    fatal_events = 0;
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.cb);
      if (control_vif.cb.has_fatal_packet === 1) begin
        fatal_events++;
        `uvm_info("fatal_event", $sformatf("parity 0b%0b, untaken 0b%0b",
            control_vif.had_parity_error, control_vif.has_unread_message), UVM_LOW)
      end
    end
  endtask

  virtual function void write(sideband_packet t);
    note_active(t);
    if (t.is_clock_pattern || t.direction != SidebandDirectionToRemote) return;
    if (waits_for_completion)
      is_answered |= is_completion(t.opcode) && t.tag == tag;
    else is_answered |= is_message(t.opcode) && t.message == wanted;
  endfunction

  local function void note_active(sideband_packet t);
    if (t.is_clock_pattern) is_active_open = 0;
    else if (t.direction == SidebandDirectionFromRemote &&
             t.message == SidebandMsgLinkMgmtRdiReqActive) begin
      is_active_open = 1;
      active_request_time = $realtime;
    end else if (t.direction == SidebandDirectionToRemote &&
                 t.message == SidebandMsgLinkMgmtRdiRspActive) is_active_open = 0;
  endfunction
endclass
