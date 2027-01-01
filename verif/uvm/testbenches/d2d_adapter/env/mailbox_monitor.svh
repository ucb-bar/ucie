// Reports an access twice, when the Adapter accepts it and when it has the
// result. After the link reset by software the registers read as if never used
class mailbox_monitor extends uvm_monitor;
  virtual mailbox_if mailbox_vif;
  uvm_analysis_port #(mailbox_access) started_port;
  uvm_analysis_port #(mailbox_access) finished_port;

  `uvm_component_utils(mailbox_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    started_port = new("started_port", this);
    finished_port = new("finished_port", this);
  endfunction

  virtual task run_phase(uvm_phase phase);
    mailbox_access access;
    bit was_link_reset;
    realtime offered_at = -1s;
    bit was_shown;
    forever begin
      @(mailbox_vif.monitor_cb);
      if (mailbox_vif.monitor_cb.reset !== 0) begin
        access = null;
        continue;
      end
      if (access != null && !was_shown) access.shown_at = $realtime;

      // Link reset is judged separately
      if (access != null && was_shown && !was_link_reset &&
          mailbox_vif.monitor_cb.result_valid !== 1) access.was_taken_back = 1;
      was_shown = mailbox_vif.monitor_cb.result_valid === 1;
      if (access != null && mailbox_vif.monitor_cb.result_valid === 1 &&
          mailbox_vif.monitor_cb.result_ready === 1) begin
        finish(access, mailbox_vif.monitor_cb.result);
        access = null;
      end
      if (access != null && mailbox_vif.monitor_cb.result_valid !== 1)
        access.last_seen_open = $realtime;
      if (access != null && was_link_reset) begin
        finish(access, '0);
        access = null;
      end
      was_link_reset = mailbox_vif.monitor_cb.link_reset !== 0;
      if (mailbox_vif.monitor_cb.request_valid !== 1) offered_at = -1s;
      else if (offered_at < 0) offered_at = $realtime;
      if (mailbox_vif.monitor_cb.request_valid === 1 &&
          mailbox_vif.monitor_cb.request_ready === 1) begin
        access = mailbox_access::type_id::create("access");
        access.offered_at = offered_at;
        access.unpack_request(mailbox_vif.monitor_cb.request);
        `uvm_info("request", access.convert2string(), UVM_HIGH)
        started_port.write(access);
        was_shown = 0;
      end
    end
  endtask

  local function void finish(mailbox_access access, mailbox_result_s result);
    access.result = result;
    access.ended_at = $realtime;
    `uvm_info("result", access.result_text(), UVM_HIGH)
    finished_port.write(access);
  endfunction
endclass
