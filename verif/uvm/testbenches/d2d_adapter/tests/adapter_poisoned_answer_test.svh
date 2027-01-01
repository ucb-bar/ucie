// Uses the mailbox with a remote whose answers are often poisoned, also those
// without data
class adapter_poisoned_answer_test extends adapter_mailbox_test;
  `uvm_component_utils(adapter_poisoned_answer_test)

  localparam int unsigned POISON_PERCENT = 60;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();

    // Remote always answers, so that each run has poisoned answers
    cfg.m_remote_agent_cfg.silent_percent = 0;
    cfg.m_remote_agent_cfg.poison_percent = POISON_PERCENT;
  endfunction
endclass
