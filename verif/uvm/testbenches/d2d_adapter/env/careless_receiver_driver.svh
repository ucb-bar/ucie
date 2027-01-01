// Protocol Layer whose lp_rx_active_sts doesn't follow pl_rx_active_req for
// some clocks
class careless_receiver_driver extends fdi_protocol_driver;
  local int unsigned wrong_clocks;

  `uvm_component_utils(careless_receiver_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Returns once the pin is correct again
  task answer_wrongly(int unsigned clocks);
    wrong_clocks = clocks;
    wait (wrong_clocks == 0);
    @(layer_vif.upper_cb);
  endtask

  function bit is_receiver_steady();
    return layer_vif.pl_rx_active_req === layer_vif.lp_rx_active_sts;
  endfunction

  protected virtual function void step_engines();
    super.step_engines();
    if (wrong_clocks == 0) return;
    next.lp_rx_active_sts = !next.lp_rx_active_sts;
    wrong_clocks--;
  endfunction
endclass
