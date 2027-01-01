// Trains both dies by software and checks traffic in both directions
class ucie_link_test extends ucie_base_test;
  int unsigned num_words = 256;

  `uvm_component_utils(ucie_link_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    void'($value$plusargs("NUM_WORDS=%d", num_words));
  endfunction

  task main_phase(uvm_phase phase);
    ucie_link_vseq vseq = ucie_link_vseq::type_id::create("vseq");
    vseq.num_words = num_words;
    phase.raise_objection(this, "the virtual sequence runs");
    fork begin
      fork
        vseq.start(env.vsequencer);
        begin
          #(cfg.run_limit);
          `uvm_fatal("run_time_limit", $sformatf(
            "expected the end within %0.0f ms, %s is in %s and %s in %s",
            cfg.run_limit / 1ms, cfg.log[0].get_name(),
            cfg.log[0].state().name(), cfg.log[1].get_name(),
            cfg.log[1].state().name()))
        end
      join_any
      disable fork;
    end join
    phase.drop_objection(this, "the virtual sequence runs");
  endtask
endclass
