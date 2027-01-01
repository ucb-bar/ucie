// The pending requests of one die
class sideband_open_requests;
  realtime messages[sideband_msg_e];

  // Requests that a LinkError ended, although a response may still arrive
  bit abandoned[sideband_msg_e];

  // Arrival time of such a response. The next request may have been sent before
  // it.
  realtime late_response_time[sideband_msg_e];

  sideband_packet accesses[bit [4:0]];

  // Time at which the transmission of the request ended
  realtime send_end_time[bit [4:0]];
  int credits;
endclass
