// Checks that the Adapter of one die neither requests nor grants Active while
// its RDI is in Retrain. Messages that the Physical Layer accepted before the
// Retrain may still leave.
class active_order_checker extends uvm_subscriber #(sb_packet);
  virtual phy_log_if phy_log_vif;

  // Longest time that such a message waited behind other sideband traffic
  realtime           queue_time;

  // Number of judged messages
  int unsigned       seen;

  local realtime entered        = 0;
  local realtime active_left_at = 0;

  `uvm_component_utils(active_order_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    bit inside_it;
    forever begin
      @(posedge phy_log_vif.clock);
      if (phy_log_vif.rdi_state === FdiStateRetrain && !inside_it) entered = $realtime;
      if (phy_log_vif.rdi_state !== FdiStateRetrain && inside_it)  active_left_at    = $realtime;
      inside_it = phy_log_vif.rdi_state === FdiStateRetrain;
    end
  endtask

  // Message is only known once its last bit was sent
  function void write(sb_packet t);
    if (!(t.msg_name() inside {"LinkMgmt.Adapter0.Req.Active",
                               "LinkMgmt.Adapter0.Rsp.Active"})) return;
    seen++;
    if (entered > 0 && t.start_time > entered + queue_time &&
        (active_left_at < entered || t.start_time < active_left_at))
      `uvm_error("active_order", $sformatf(
        "expected no %s with RDI in Retrain, it was sent %0.0f ns after the entry",
        t.msg_name(), (t.start_time - entered) / 1ns))
  endfunction
endclass
