// Cuts the Valid wire from die A while the link sweeps its clock, so that no
// phase can pass. The search has to report this result, and not that it never
// started.
class ucie_dead_sweep_vseq extends ucie_link_vseq;
  localparam realtime POLL = 10ns;

  `uvm_object_utils(ucie_dead_sweep_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task bring_up();
    virtual link_if link_vif = cfg.link_cfg[0].link_vif;
    fork begin
      fork
        super.bring_up();
        forever begin
          link_vif.cut(cfg.log[0].state() == LtsmStateDataTrainCenter1);
          #(POLL);
        end
      join_any
      disable fork;
    end join
    link_vif.cut(0);
  endtask
endclass
