// Adapter driver that is slow only in the stall handshake
class held_stall_driver extends layer_upper_driver #(virtual rdi_if);
  random_delay stall_delay;

  `uvm_component_utils(held_stall_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    stall_delay = random_delay::type_id::create("stall_delay");
    stall_answer.answer_delay = stall_delay;
  endfunction

  task wait_for_stall();
    wait (now.lp_stallack === 1);
  endtask

  task wait_for_stall_end();
    wait (now.pl_stallreq === 0 && now.lp_stallack === 0);
  endtask
endclass
