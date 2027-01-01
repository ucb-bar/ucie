// Checks one register request to the local registers and its completion, from
// the local Protocol Layer on FDI or from the remote on RDI. The rules of the
// two ports check the format of a completion and that each request has one.

module register_access_props
  import spec_fdi_pkg::*, register_map_pkg::*;
#(
  // Source id of the requesters on this port
  parameter logic [2:0] IS_REQUESTER = ID_PROTOCOL
) (
  input logic clk,
  input logic rst,

  // Complete request with good parity, and a complete completion in the other
  // direction
  input logic req_last,
  input header_t req_header,
  input logic [63:0] req_data,
  input logic cpl_last,
  input header_t cpl_header,
  input logic [63:0] cpl_data,

  // Request of the other port, which uses the same registers
  input logic other_port_asks,
  input logic [7:0] other_port_enables,

  // Request of either port with the watched enables is in the block and
  // hasn't reached the registers yet. This is an internal signal of the block.
  // A 1 can only keep tracking off, and assert_request_path_inv_way_watch_back
  // proves that it doesn't stay high with nothing there.
  input logic alike_inside,

  // There is no Link, so no answer is expected any more
  input logic nobody_waits,
  input logic regs_req,
  input logic regs_write,
  input logic regs_is_64,
  input logic [23:0] regs_offset,
  input logic [7:0] regs_enables,
  input logic [63:0] regs_wdata,
  input logic regs_resp,
  input logic [63:0] regs_rdata,
  input logic regs_unsupported,
  input logic regs_error,

  // From the cycle in which this rises the registers accept and answer requests
  input logic regs_play_along,

  // Arbitrary tag and an arbitrary pattern of byte enables, which never
  // change. The registers receive the enables, so they identify the watched
  // request.
  input logic [4:0] tracked_tag,
  input logic [7:0] watched_enables
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assume_register_access_watched_byte_enables_stable: assume property (disable iff (1'b0)
    $stable(watched_enables));

  /////////////////////
  // Watched request //
  /////////////////////
  // A request is executed by its defined fields, and its reserved bits may have
  // any value
  function automatic header_t meaning_of(header_t h);
    return header_t'(sideband_packet_pkg::without_reserved(h));
  endfunction

  // From the remote only the upper bit of the destination counts, as
  // "dstid[1:0] is Reserved" for its requests. Its Physical Layer has a source
  // id there as well.
  localparam bit FROM_REMOTE = IS_REQUESTER == ID_ADAPTER;
  function automatic logic is_for_us(logic [2:0] dstid);
    return FROM_REMOTE ? dstid[2] : dstid inside {ID_ADAPTER, ID_PHYSICAL};
  endfunction
  function automatic logic may_ask(logic [2:0] srcid);
    return srcid == IS_REQUESTER || FROM_REMOTE && srcid == ID_PHYSICAL;
  endfunction

  // Poison, a management opcode, an undefined source or destination, or an
  // address without a register block is refused. The spec requires this for
  // poison and the locators, and the rest is a design decision.
  function automatic logic is_refused(header_t h);
    return h.ep || !may_ask(h.srcid) || !is_for_us(h.dstid) ||
      !is_memory(h.opcode) && !is_config(h.opcode) ||
      !in_map(is_config(h.opcode), is_64_bit(h.opcode), meaning_of(h).addr);
  endfunction

  wire asks = req_last && req_header.be == watched_enables &&
    req_header.tag == tracked_tag && !nobody_waits;
  wire answers = cpl_last && cpl_header.tag == tracked_tag;
  wire [2:0] status = cpl_header.addr[2:0];
  wire answers_last = answers && status != CPL_STALL;

  logic open;
  header_t header;
  logic [63:0] data;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {open, header, data} <= '0;
    end else begin
      open <= asks || open && !answers_last && !nobody_waits;
      if (asks) {header, data} <= {req_header, req_data};
    end
  end

  // Another request with these enables would look the same to the registers,
  // and so would one that was dropped inside. In a short request only the lower
  // four count. Tracking pauses until none of them is left.
  function automatic logic looks_alike(logic [7:0] enables);
    return enables[3:0] == watched_enables[3:0];
  endfunction
  wire others_ask = other_port_asks && looks_alike(other_port_enables) ||
    req_last && looks_alike(req_header.be) && !asks || open && nobody_waits;
  logic other_asked, asking;
  wire none_left = !open && !asking && !alike_inside;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) other_asked <= 1'b0;
    else other_asked <= others_ask || other_asked && !none_left;
  end

  ////////////////////////////////////
  // Register access and completion //
  ////////////////////////////////////
  wire reaches = regs_req && looks_alike(regs_enables) && !other_asked &&
    !others_ask;

  // Adapter sends the registers one request at a time, so the next answer
  // belongs to the watched request
  logic regs_busy, reached, answered;

  assert_register_access_one_at_a_time: assert property (
      regs_req |-> !regs_busy || regs_resp
  );
  wire its_answer = regs_resp && asking;
  logic [63:0] rdata;
  logic unsupported, error;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {regs_busy, asking, reached, answered} <= '0;
      {rdata, unsupported, error} <= '0;
    end else begin
      regs_busy <= regs_req || regs_busy && !regs_resp;
      asking <= reaches || asking && !regs_resp;
      reached <= open && !answers_last && (reached || reaches);
      answered <= open && !answers_last && !reaches &&
        (answered || its_answer);
      if (its_answer) begin
        {rdata, unsupported, error} <= {regs_rdata, regs_unsupported,
                                        regs_error};
      end
    end
  end

  // It reaches the registers once and unchanged, and not at all if it has to be
  // refused. A second write could do more than the first, and so could a second
  // read.
  assert_register_access_only_open_allowed_reaches_regs: assert property (
      reaches |-> open && !is_refused(header)
  );

  assert_register_access_reaches_regs_once: assert property (reaches |-> !reached);

  assert_register_access_opcode_kind_unchanged: assert property (
      reaches |-> regs_write == is_write(header.opcode) &&
        regs_is_64 == is_64_bit(header.opcode)
  );

  assert_register_access_byte_enables_unchanged: assert property (
      reaches |-> regs_enables == meaning_of(header).be
  );

  assert_register_access_offset_matches_address: assert property (
      reaches |-> regs_offset == offset_of(is_config(header.opcode),
                                           meaning_of(header).addr)
  );

  assert_register_access_write_data: assert property (
      reaches && regs_write |-> (regs_is_64 ? regs_wdata == data :
        regs_wdata[31:0] == data[31:0])
  );

  // Status is that of the registers, and the Adapter refuses only what it
  // has to
  wire known = open && !other_asked;
  wire has_to_refuse = is_refused(header);

  assert_register_access_success_only_after_clean_access: assert property (
      answers && known && status == CPL_SUCCESS |->
        answered && !unsupported && !error
  );

  assert_register_access_abort_only_on_reg_error: assert property (
      answers && known && status == CPL_ABORT |-> answered && error
  );

  assert_register_access_unsupported_has_reason: assert property (
      answers && known && status == CPL_UNSUPPORTED |->
        has_to_refuse || answered && unsupported
  );

  assert_register_access_refused_gets_unsupported: assert property (
      answers_last && open && has_to_refuse |-> status == CPL_UNSUPPORTED
  );

  // Refused request is returned as it was sent, with its reserved bits, and
  // the reserved bits of the completion are 0
  assert_register_access_header_back: assert property (
      answers && open && status inside {CPL_UNSUPPORTED, CPL_ABORT} |->
        cpl_header.opcode == CPL_DATA_64 && cpl_data == header
  );

  assert_register_access_enables_back: assert property (
      answers && open |-> cpl_header.be == header.be
  );

  assert_register_access_answer_clean: assert property (
      cpl_last |-> {cpl_header.rsvd_60_59, cpl_header.rsvd_28_27,
                    cpl_header.rsvd_13_6, cpl_header.addr[23:3]} == '0
  );

  // Read returns the data of the registers
  assert_register_access_read_data: assert property (
      answers && known && status == CPL_SUCCESS && !is_write(header.opcode) |->
        (is_64_bit(header.opcode) ? cpl_data == rdata :
          cpl_data[31:0] == rdata[31:0])
  );

  assert_register_access_eventually_answered: assert property (
      open && regs_play_along |-> s_eventually (answers_last || nobody_waits)
  );

  cover_register_access_read_succeeds: cover property (
      answers && known && status == CPL_SUCCESS && !is_write(header.opcode)
  );

  cover_register_access_write_succeeds: cover property (
      answers && known && status == CPL_SUCCESS && is_write(header.opcode)
  );

  cover_register_access_aborted: cover property (answers && known && status == CPL_ABORT);

  cover_register_access_remote_unsupported: cover property (
      answers && known && status == CPL_UNSUPPORTED && answered
  );

  cover_register_access_refused: cover property (answers_last && is_refused(header));

  cover_register_access_refused_source: cover property (
      answers_last && open && !may_ask(header.srcid)
  );

  cover_register_access_refused_destination: cover property (
      answers_last && open && !is_for_us(header.dstid)
  );

  // Executed with a reserved bit set in the header, in the address and, for a
  // short request, in the enables
  cover_register_access_reserved_header: cover property (answers && known &&
    status == CPL_SUCCESS && {header.rsvd_60_59, header.rsvd_28_27,
                              header.rsvd_13_6} != '0);

  cover_register_access_reserved_address: cover property (answers && known &&
    status == CPL_SUCCESS && header.addr != meaning_of(header).addr);

  cover_register_access_reserved_enables: cover property (answers && known &&
    status == CPL_SUCCESS && header.be != meaning_of(header).be);

  cover_register_access_memory_request: cover property (reaches && is_memory(header.opcode));

  cover_register_access_config_request: cover property (reaches && is_config(header.opcode));

  // Tracking has resumed and checks a request, although another one with the
  // same enables came before it, from the other port only or from this port
  // only
  logic [1:0] alike_before, behind_alike;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {alike_before, behind_alike} <= '0;
    end else begin
      if (other_port_asks && looks_alike(other_port_enables)) begin
        alike_before[0] <= 1'b1;
      end
      if (req_last && looks_alike(req_header.be) && !asks) begin
        alike_before[1] <= 1'b1;
      end
      if (asks) behind_alike <= alike_before;
    end
  end

  cover_register_access_behind_alike_other: cover property (
      answers && known && status == CPL_SUCCESS && behind_alike == 2'b01
  );

  cover_register_access_behind_alike_own: cover property (
      answers && known && status == CPL_SUCCESS && behind_alike == 2'b10
  );

  // With a request of the other port before it
  cover_register_access_behind_other: cover property (
      other_port_asks && open && !reached ##[1:$] reaches
  );

endmodule
