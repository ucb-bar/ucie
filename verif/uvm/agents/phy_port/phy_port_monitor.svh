// Reports each change of the rate when it is requested. The later times are
// filled in when the pins show them
class phy_port_monitor extends uvm_monitor;
  phy_port_cfg                         cfg;
  uvm_analysis_port #(rate_change_item) ap;

  `uvm_component_utils(phy_port_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    virtual phy_port_if phy_port_vif  = cfg.phy_port_vif;
    rate_change_item    last = null;
    logic               req  = 1'b0;
    forever begin
      @(phy_port_vif.cb);
      if (phy_port_vif.cb.rate_req === 1'b1 && req !== 1'b1) begin
        last       = rate_change_item::type_id::create("last");
        last.rate  = phy_port_vif.cb.rate;
        last.request_time = $realtime;
        ap.write(last);
      end
      req = phy_port_vif.cb.rate_req;
      if (last == null) continue;
      if (last.answered == 0 && phy_port_vif.cb.rate_ack === 1'b1)
        last.answered = $realtime;
      if (last.answered > 0 && last.locked == 0 && phy_port_vif.cb.lock === 1'b1)
        last.locked = $realtime;
      if (last.answered > 0 && last.over == 0 && phy_port_vif.cb.rate_ack === 1'b0)
        last.over = $realtime;
    end
  endtask
endclass
