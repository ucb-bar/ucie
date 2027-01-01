// Checker of the mailbox with a planted fault. It receives a wrong result after
// a reset or a failed access
class faulty_reset_checker extends mailbox_checker;
  local register_fault fault;
  local bit            answer_is_left_over;
  local sideband_packet answer;

  // Link reset had ended in the clock of the trigger
  local realtime triggered_at;
  local bit      trigger_is_lost;

  // Access that the link reset by software ended while its request waited for
  // the wake of the PHY
  local mailbox_access canceled;
  local virtual rdi_if rdi_vif;

  `uvm_component_utils(faulty_reset_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
    if (!uvm_config_db #(virtual rdi_if)::get(get_parent(), "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no rdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      send_canceled_requests();
    join
  endtask

  local task send_canceled_requests();
    forever begin
      sideband_packet request;
      wait (canceled != null);
      do @(rdi_vif.monitor_cb);
      while (rdi_vif.monitor_cb.pins.pl_wake_ack !== 1);
      request = sideband_packet::type_id::create("request");
      request.location = SidebandLocationRdi;
      request.direction = SidebandDirectionToRemote;
      request.opcode = canceled.opcode;
      request.address = canceled.address_sent();
      request.byte_enable = canceled.byte_enable_sent();
      request.data = canceled.data;
      request.start_time = $realtime;
      canceled = null;
      fault.moments++;
      super.note_message(request);
    end
  endtask

  protected virtual function void note_link_reset();
    super.note_link_reset();
    answer_is_left_over |= is_waiting_to_leave();
  endfunction

  virtual function void write_started(mailbox_access access);
    answer = null;
    triggered_at = $realtime;
    trigger_is_lost = 0;
    super.write_started(access);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    super.note_register_event(item);
    trigger_is_lost |= fault.kind == RegisterFaultLosesTriggerAfterLinkReset &&
                       item.past_settings.link_reset &&
                       !item.settings.link_reset && is_waiting_to_leave() &&
                       triggered_at == $realtime;
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (trigger_is_lost && (is_completion(packet.opcode) ||
                            is_register_request(packet.opcode))) return;
    if (is_completion(packet.opcode) && packet.direction == SidebandDirectionFromRemote &&
        !packet.is_stall()) answer = packet;
    super.note_message(packet);
  endfunction

  local function void spoil_data(mailbox_access access);
    if (answer == null) return;
    if (fault.kind == RegisterFaultChangesOverwrittenData &&
        access.later_writes.size() != 0 && carries_data(answer.opcode) &&
        access.result.status == MailboxStatusSuccess) begin
      change_byte(access);
      fault.moments++;
    end
    if (fault.kind == RegisterFaultChangesHeldData &&
        answer.status != SidebandStatusSuccessfulCompletion) begin
      access.data_seen.push_back(~access.data);
      fault.moments++;
    end
    if (fault.kind == RegisterFaultShowsPoisonedData && answer.poison &&
        carries_data(answer.opcode)) begin
      access.data_seen.push_back(answer.data);
      fault.moments++;
    end
  endfunction

  // New value is neither that of the completion nor that of a write
  local function void change_byte(mailbox_access access);
    byte unsigned used[$] = '{answer.data[7:0], access.result.data[7:0]};
    foreach (access.later_writes[i])
      used.push_back(access.later_writes[i].data[7:0]);
    while (access.result.data[7:0] inside {used}) access.result.data[7:0]++;
  endfunction

  virtual function void write_finished(mailbox_access access);
    mailbox_access changed;
    if (!$cast(changed, access.clone())) `uvm_fatal("clone", "not an access")
    if (fault.kind == RegisterFaultSucceedsAfterReset && was_cut_off(access)) begin
      changed.result.status = MailboxStatusSuccess;
      fault.moments++;
    end
    if (fault.kind == RegisterFaultSucceedsAfterLinkReset && was_reset &&
        is_waiting_to_leave()) begin
      changed.result.status = MailboxStatusSuccess;
      fault.moments++;
    end
    if (fault.kind == RegisterFaultAnswersAfterLinkReset && answer_is_left_over &&
        !was_reset && access.result.status == MailboxStatusSuccess) begin
      changed.result.status = MailboxStatusUnsupported;
      answer_is_left_over = 0;
      fault.moments++;
    end
    if (fault.kind == RegisterFaultSendsCanceledRequest && was_reset &&
        is_waiting_to_leave()) canceled = access;
    if (trigger_is_lost) begin
      changed.result = '0;
      trigger_is_lost = 0;
      fault.moments++;
    end
    spoil_data(changed);
    super.write_finished(changed);
  endfunction
endclass
