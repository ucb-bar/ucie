// Adapter environment with a model in place of the design
class adapter_selftest_env extends adapter_env;
  adapter_model model;

  // Model completes its stalls and its words before it follows, so it needs
  // a longer limit than the one in the config, which is for the design
  //
  // Spec sets no time for this, so the limit belongs to the testbench. The
  // longest exit in 40 seeds with resets took 43 clocks, and 60 leaves some
  // margin. The response time of the Protocol Layer is added to it
  localparam int unsigned MODEL_FOLLOW_CLOCKS = 60;

  // Response of the model waits for its turn on the bus
  localparam int unsigned MODEL_AT_ONCE_CLOCKS = 40;

  `uvm_component_utils(adapter_selftest_env)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(model_rdi_driver::get_type(),
                                                   "model.rdi.*", this);
    fdi_adapter_driver::type_id::set_inst_override(model_fdi_driver::get_type(),
                                                   "model.fdi.*", this);
    super.build_phase(phase);
    cfg.passes_words_at_once = 0;
    cfg.linkerror_follow_clocks = MODEL_FOLLOW_CLOCKS;
    cfg.waits_for_protocol_layer = 1;
    cfg.limits_exit_time = 0;
    cfg.at_once_clocks = MODEL_AT_ONCE_CLOCKS;
    model = adapter_model::type_id::create("model", this);
    model.has_separate_clocks = cfg.m_fdi_agent_cfg.has_separate_clocks;
    model.crossing_clocks = cfg.crossing_clocks();
  endfunction
endclass
