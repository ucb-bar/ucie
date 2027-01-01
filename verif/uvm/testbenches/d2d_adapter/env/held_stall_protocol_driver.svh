// Protocol Layer that is slow only in the stall handshake or only with its
// receiver. The spec limits neither
class held_stall_protocol_driver extends fdi_protocol_driver;
  random_delay stall_delay;
  random_delay receiver_delay;

  `uvm_component_utils(held_stall_protocol_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    stall_delay = random_delay::type_id::create("stall_delay");
    stall_answer.answer_delay = stall_delay;
    receiver_delay = random_delay::type_id::create("receiver_delay");
    receiver_delay.copy(cfg.acknowledge_delay);
    receiver_answer.answer_delay = receiver_delay;
  endfunction

  // Answer that is high stays high until this is released
  function void hold_answer(bit is_stall, bit stays_up);
    if (is_stall) stall_answer.stays_up = stays_up;
    else receiver_answer.stays_up = stays_up;
  endfunction

  task wait_for_stall();
    wait (now.lp_stallack === 1 && now.pl_stallreq === 1);
  endtask

  task wait_for_release();
    wait (now.pl_stallreq === 0);
  endtask

  task wait_for_shut_receiver();
    wait (now.lp_rx_active_sts === 0);
  endtask

  task wait_for_stall_end();
    wait (now.lp_stallack === 0 && now.pl_stallreq === 0);
  endtask
endclass
