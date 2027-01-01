// Covers the order and the overlap of packets
class sideband_link_coverage extends uvm_subscriber #(sideband_packet);
  sideband_config cfg;

  `uvm_component_utils(sideband_link_coverage)

  local bit is_open[2][4];
  local realtime last_packet;
  local bit follows_quickly;
  local bit both_sides_request;
  local int unsigned accesses_open[2];
  local sideband_direction_e direction;

  localparam int unsigned QUICK_BITS = 200;

  covergroup traffic;
    option.per_instance = 1;
    option.comment = "back to back packets and open requests";
    direction: coverpoint direction;
    back_to_back: coverpoint follows_quickly;
    accesses: coverpoint accesses_open[direction] {
      bins none = {0};
      bins some = {[1:3]};
      bins full = {4};
    }
    crossing_requests: coverpoint both_sides_request {
      option.comment = "either side can start the exchange";
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    traffic = new();
  endfunction

  virtual function void write(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    if (t.is_clock_pattern) return;
    direction = t.direction;
    follows_quickly = $realtime - last_packet < QUICK_BITS * cfg.unit_interval;
    last_packet = $realtime;
    if (is_register_request(t.opcode)) accesses_open[t.direction]++;
    if (is_completion(t.opcode) && !t.is_stall() &&
        accesses_open[!t.direction] > 0) accesses_open[!t.direction]--;
    if (messages.is_link_management_request(t.message))
      is_open[t.direction][t.message_code[2:1]] = 1;
    both_sides_request = 0;
    if (is_message(t.opcode))
      both_sides_request = is_open[0][t.message_code[2:1]] &&
                           is_open[1][t.message_code[2:1]];
    if (messages.is_link_management_response(t.message) && !t.is_stall())
      is_open[!t.direction][(t.message_code - 1) >> 1] = 0;
    traffic.sample();
  endfunction
endclass
