// Adds the checkers for the receiver handshake, the bring-up and the data
// format to the shared monitor
class fdi_monitor extends layer_monitor #(virtual fdi_if);
  fdi_receiver_checker receiver_checker;
  fdi_bring_up_checker bring_up_checker;
  fdi_format_checker format_checker;

  `uvm_component_utils(fdi_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void build_checkers();
    super.build_checkers();
    receiver_checker =
        fdi_receiver_checker::type_id::create("receiver_checker", this);
    receiver_checker.cfg = cfg;
    bring_up_checker =
        fdi_bring_up_checker::type_id::create("bring_up_checker", this);
    bring_up_checker.cfg = cfg;
    format_checker =
        fdi_format_checker::type_id::create("format_checker", this);
    format_checker.cfg = cfg;
    watchers.push_back(receiver_checker);
    watchers.push_back(bring_up_checker);
    watchers.push_back(format_checker);
  endfunction

  protected virtual function bit is_receiver_open(layer_pins_s now);
    return is_receiver_active(now);
  endfunction

  protected virtual function void find_events(layer_pins_s now);
    super.find_events(now);
    time_handshake(LayerEventReceiverOpened, now.pl_rx_active_req, now.lp_rx_active_sts,
                   past.lp_rx_active_sts, now);
    if (!now.pl_rx_active_req && past.pl_rx_active_req)
      publish_event(LayerEventReceiverClosing, now);
    if (!now.lp_rx_active_sts && past.lp_rx_active_sts)
      publish_event(LayerEventReceiverClosed, now);
  endfunction
endclass
