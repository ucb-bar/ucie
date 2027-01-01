// Prints the pins of both sides on every edge between +trace_from and
// +trace_to, for debugging without a waveform viewer
module pin_trace (
  fdi_if fdi,
  protocol_user_if user
);
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import layer_types_pkg::*;
  import protocol_user_types_pkg::*;
  `include "uvm_macros.svh"

  int unsigned from = 0;
  int unsigned to = 0;

  initial begin
    void'($value$plusargs("trace_from=%d", from));
    void'($value$plusargs("trace_to=%d", to));
  end

  function automatic void show(string clock_name);
    layer_pins_s pins = $sampled(fdi.pins);
    string down = $sformatf("down %b%b%b %h", pins.lp_valid, pins.lp_irdy,
                            pins.pl_trdy, $sampled(fdi.lp_data[15:0]));
    string up = $sformatf("up %b%b %h", pins.pl_valid, pins.pl_error,
                          $sampled(fdi.pl_data[15:0]));
    string above = $sformatf("user %b%b %h rx %b %h asks %b",
                             $sampled(user.word_valid),
                             $sampled(user.word_ready),
                             $sampled(user.word[15:0]),
                             $sampled(user.received_valid),
                             $sampled(user.received_word[15:0]),
                             $sampled(user.requests));
    user_status_s status = $sampled(user.status);
    string stored = $sformatf("proto %b vld %b told %b %h %h", pins.pl_protocol,
                              pins.pl_protocol_vld, status.protocol_valid,
                              status.protocol, status.format);
    string told = $sformatf("errors %b%b%b enabled %b told %b",
                            pins.pl_cerror, pins.pl_nferror,
                            pins.pl_trainerror, $sampled(user.enables),
                            {status.correctable_error, status.nonfatal_error,
                             status.fatal_error,
                             status.uncorrectable_error});
    if ($realtime < from || $realtime > to) return;
    `uvm_info("pin", $sformatf(
        {"%s %s req %h lerr %b stall %b%b rx %b%b pres %b %s %s %s %s %s ",
         "cfg %b %h crd %b"},
        clock_name, status_name(pins.pl_state_sts), pins.lp_state_req,
        pins.lp_linkerror, pins.pl_stallreq, pins.lp_stallack,
        pins.pl_rx_active_req, pins.lp_rx_active_sts,
        pins.pl_inband_pres, down, up, above, told, stored,
        pins.pl_cfg_vld, pins.pl_cfg, pins.lp_cfg_crd),
        UVM_LOW)
  endfunction

  always @(posedge user.clock) show("C ");
  always @(posedge user.transmit_clock) show(" T");
  always @(posedge user.receive_clock) show(" R");
endmodule
