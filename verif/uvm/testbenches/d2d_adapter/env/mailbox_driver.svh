// Models the mailbox registers. An item is done once its result is available,
// as software can't start another access before. The link reset by software
// clears the registers, so an access ends with it
class mailbox_driver extends uvm_driver #(mailbox_access);
  virtual mailbox_if mailbox_vif;
  int unsigned ready_percent = 70;

  `uvm_component_utils(mailbox_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    mailbox_vif.driver_cb.request_valid <= 0;
    mailbox_vif.driver_cb.result_ready <= 0;
    forever begin
      seq_item_port.get_next_item(req);
      fork begin
        fork
          perform(req);
          @(mailbox_vif.driver_cb iff mailbox_vif.driver_cb.reset !== 0 ||
                              mailbox_vif.driver_cb.link_reset !== 0);
        join_any
        disable fork;
      end join
      mailbox_vif.driver_cb.request_valid <= 0;
      mailbox_vif.driver_cb.result_ready <= 0;
      while (mailbox_vif.driver_cb.link_reset !== 0) @(mailbox_vif.driver_cb);
      seq_item_port.item_done();
    end
  endtask

  protected virtual task perform(mailbox_access access);
    repeat (access.gap + 1) @(mailbox_vif.driver_cb);
    mailbox_vif.driver_cb.request <= access.pack_request();
    mailbox_vif.driver_cb.request_valid <= 1;
    do @(mailbox_vif.driver_cb);
    while (!(mailbox_vif.driver_cb.request_valid === 1 &&
             mailbox_vif.driver_cb.request_ready === 1));
    mailbox_vif.driver_cb.request_valid <= 0;
    do begin
      mailbox_vif.driver_cb.result_ready <= happens(ready_percent);
      @(mailbox_vif.driver_cb);
    end while (!(mailbox_vif.driver_cb.result_valid === 1 &&
                 mailbox_vif.driver_cb.result_ready === 1));
    access.result = mailbox_vif.driver_cb.result;
    mailbox_vif.driver_cb.result_ready <= 0;
  endtask
endclass
