// Local Adapter takes the link to LinkError, and the remote starts a
// training during that time. No part of its pattern may reach the Adapter, and
// the link comes up afterwards
class pattern_in_linkerror_test extends link_up_test;
  localparam int unsigned PATTERN_NS_MOST = 20000;

  `uvm_component_utils(pattern_in_linkerror_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
  endfunction

  virtual task run_stimulus();
    layer_link_error_sequence error =
        layer_link_error_sequence::type_id::create("error");
    super.run_stimulus();
    error.start(env.adapter.sequencer);
    wait (env.remote.status.state == StateSbInit);
    #($urandom_range(PATTERN_NS_MOST) * 1ns);
    if (env.adapter.monitor.link.status != StatusLinkError)
      `uvm_error("linkerror_held", "expected LinkError for the whole requested time")
    bring_up_link();
    exchange_data();
  endtask
endclass
