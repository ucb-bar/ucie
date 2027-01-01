// Random activity on all sides, with many training messages and register
// packets on the Lane. Some of these have the bit pattern of a link message in
// its fields. The block must ignore them
class rdi_foreign_packet_test extends rdi_controller_test;
  localparam int unsigned TALK_PERCENT = 40;
  localparam int unsigned REGISTER_PERCENT = 40;
  localparam int unsigned UNDEFINED_SOURCE_PERCENT = 10;

  `uvm_component_utils(rdi_foreign_packet_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    situation_log::expect_one("register_packet_like_link_message");
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.lane.talk_percent = TALK_PERCENT;
    env.lane.register_percent = REGISTER_PERCENT;
    env.lane.undefined_source_percent = UNDEFINED_SOURCE_PERCENT;
  endfunction
endclass
