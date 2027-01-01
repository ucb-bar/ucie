// Receiver handshake is only defined in states with a link, so the state is
// a part of the condition
function automatic bit is_receiver_active(layer_pins_s pins);
  return pins.pl_rx_active_req === 1 && pins.lp_rx_active_sts === 1 &&
         may_open_receiver(pins.pl_state_sts);
endfunction

function automatic bit may_open_receiver(logic [3:0] status);
  return is_active(status) || status inside {StatusReset, StatusRetrain};
endfunction

function automatic bit is_receiver_shut(layer_pins_s pins);
  return pins.pl_rx_active_req === 0 && pins.lp_rx_active_sts === 0;
endfunction
