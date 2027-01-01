// The Adapter requests LinkError with a pulse of one clock or a longer one on
// `lp_linkerror`, or the PHY fails, in each stable state of RDI. Random runs
// may miss some of these combinations
class rdi_ordered_linkerror_test extends rdi_controller_test;
  typedef enum int {OrderAdapterPulses, OrderAdapterHolds, OrderPhyFails} order_e;

  localparam int unsigned REST_MOST = 100;

  `uvm_component_utils(rdi_ordered_linkerror_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    adapter_cfg.wakes_partner_for_pulse = 1;
  endfunction

  virtual task run_stimulus();
    state_status_e states[$] = '{StatusReset, StatusActive, StatusRetrain,
                                 StatusLinkReset, StatusDisabled};
    order_e order = order.first();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (order.num()) begin
      states.shuffle();
      foreach (states[i]) begin
        ask_adapter_for(RequestActive);
        env.m_rdi_agent.link.wait_for_status(StatusActive);
        give_order(order, states[i]);
      end
      order = order.next();
    end
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  // Reset lasts long enough only after an exit from a down state
  local task give_order(order_e order, state_status_e place);
    case (place)
      StatusRetrain:   ask_adapter_for(RequestRetrain);
      StatusLinkReset: ask_adapter_for(RequestLinkReset);
      StatusDisabled:  ask_adapter_for(RequestDisabled);
      StatusReset:     ask_adapter_for(RequestLinkReset);
      default:         ;
    endcase
    if (place == StatusReset)
      fork
        ask_adapter_for(RequestActive);
      join_none
    env.m_rdi_agent.link.wait_for_status(place);
    if (!(place inside {StatusReset, StatusRetrain}))
      #($urandom_range(REST_MOST) * CLOCK_PERIOD);
    if (order == OrderPhyFails) env.training.report_failure();
    else begin
      layer_link_error_sequence failure =
          layer_link_error_sequence::type_id::create("failure");
      adapter_cfg.linkerror_pulse_percent = order == OrderAdapterPulses ? 100 : 0;
      failure.start(env.m_rdi_agent.sequencer);
    end
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
  endtask
endclass
