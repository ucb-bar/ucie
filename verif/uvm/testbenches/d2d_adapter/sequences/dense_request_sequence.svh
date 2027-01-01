// Register requests without a gap between them. Their fields are random, and
// some break a rule, so consecutive requests differ in most bits
class dense_request_sequence extends sideband_register_sequence;
  localparam int unsigned BROKEN_PERCENT = 25;

  // Writes use addresses without a register, as any other would change the
  // behavior of the design
  bit writes_no_register;

  `uvm_object_utils(dense_request_sequence)

  function new(string name = "");
    super.new(name);
    broken_percent = BROKEN_PERCENT;
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    make_request = super.make_request(free_tag);
    make_request.header_gap = 0;
    make_request.data_gap = 0;
    if (writes_no_register && carries_data(make_request.opcode)) begin
      bit is_long = is_64_bit_request(make_request.opcode);
      make_request.opcode = request_opcode(1, is_long, 0);
      make_request.address[19:16] = $urandom_range('hF, 1);
    end
  endfunction
endclass
