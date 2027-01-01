// The register requests on lp_cfg, their completions on pl_cfg and the credits.
// When the Protocol Layer is the DUT its rules are asserted and the Adapter's
// are assumed, and vice versa.

module fdi_config_props
  import spec_fdi_pkg::*;
#(
  parameter bit PROTOCOL_IS_DUT = 1'b1,
  parameter int NC = 32,

  // Number of requests the Adapter has room for, equal on both sides
  parameter int CREDITS = 32,

  // With 0 the Protocol Layer can't start a request
  parameter bit SENDS_REQUESTS = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic lp_cfg_vld,
  input logic [NC-1:0] lp_cfg,
  input logic lp_cfg_crd,
  input logic pl_cfg_vld,
  input logic [NC-1:0] pl_cfg,
  input logic pl_cfg_crd,

  // Arbitrary tag. What holds for the requests with it holds for all tags.
  input logic [4:0] tracked_tag,

  // From the cycle in which this rises, the registers behind the Adapter
  // respond. A Protocol Layer under test needs no such signal.
  input logic completer_is_live = 1'b1
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules skip
  // the cycle after it, which the reset rules check
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // Just out of reset, which may end before the clock has ticked
  wire from_rst = rst_q && !rst || $past(rst);
  default disable iff (rst || rst_q);

  logic req_first, req_last, req_in_progress;
  logic completion_first, completion_last, completion_in_progress;
  logic [4:0] req_opcode, completion_opcode;
  header_t req_header, completion_header;
  logic [63:0] req_data, completion_data;

  // For an Adapter under test, a bad request ends at its header
  logic req_header_done;
  fdi_packet_model #(.NC(NC), .BAD_HEADER_ENDS_PACKET(!PROTOCOL_IS_DUT),
                    .RESUMES_AFTER_BAD_HEADER(!PROTOCOL_IS_DUT)) u_request (
    .clk, .rst, .cfg_vld(lp_cfg_vld), .cfg(lp_cfg), .first(req_first),
    .last(req_last), .header_done(req_header_done),
    .packet_in_progress(req_in_progress), .opcode(req_opcode),
    .header(req_header), .data(req_data));
  fdi_packet_model #(.NC(NC)) u_completion (
    .clk, .rst, .cfg_vld(pl_cfg_vld), .cfg(pl_cfg), .first(completion_first),
    .last(completion_last), .header_done(),
        .packet_in_progress(completion_in_progress),
    .opcode(completion_opcode),
    .header(completion_header), .data(completion_data));
  wire [2:0] completion_status = completion_header.addr[2:0];

  // Adapter has to check the parity of what it receives, so a request may
  // arrive with bad parity. Nothing else in such a request can be trusted.
  wire req_has_good_parity = control_parity_good(req_header) &&
    data_parity_good(req_header, req_data);

  // Neither a message nor a request nor a completion. Its length and the
  // position of its data parity are unknown.
  wire req_opcode_unknown = req_header_done &&
      control_parity_good(req_header) &&
    !sideband_packet_pkg::is_known_opcode(req_opcode);
  wire req_is_good = req_last && req_has_good_parity && !req_opcode_unknown;
  wire req_has_bad_parity = req_last && !req_has_good_parity &&
      !req_opcode_unknown;

  /////////////
  // Credits //
  /////////////
  localparam int COUNT_WIDTH = $clog2(CREDITS + 1) + 1;

  // Request takes a credit as it starts, whatever data it has. These are the
  // requests sent, and the requests sent completely, that have no credit
  // returned yet. A bad request that looks like a completion may never return
  // its credit.
  logic [COUNT_WIDTH-1:0] credits_pending, reqs_without_credit;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {credits_pending, reqs_without_credit} <= '0;
    end else begin
      credits_pending <= credits_pending + COUNT_WIDTH'(req_first) -
        COUNT_WIDTH'(pl_cfg_crd);
      reqs_without_credit <= reqs_without_credit +
        COUNT_WIDTH'(req_last && !is_completion(req_opcode)) -
        COUNT_WIDTH'(pl_cfg_crd);
    end
  end
  property p_req_has_credit;
    req_first |-> credits_pending < COUNT_WIDTH'(CREDITS);
  endproperty
  property p_credit_only_for_accepted_req; pl_cfg_crd |->
      reqs_without_credit != '0; endproperty
  property p_credit_returned_eventually;
    reqs_without_credit != '0 && completer_is_live |-> s_eventually pl_cfg_crd;
  endproperty

  //////////////
  // Requests //
  //////////////
  property p_req_low_in_reset;
    from_rst |-> !lp_cfg_vld && lp_cfg == '0 && !lp_cfg_crd;
  endproperty
  property p_req_phases_without_gap; req_in_progress |-> lp_cfg_vld; endproperty
  property p_req_opcode_is_request; req_first |-> is_request(req_opcode); endproperty
  // Contents of a bad header are meaningless, so it may have any opcode.
  // The length of a good packet with an unknown opcode cannot be determined,
  // so a gap follows it.
  property p_req_good_opcode;
    req_header_done && control_parity_good(req_header) |->
      is_request(req_opcode) || req_opcode_unknown;
  endproperty
  property p_gap_after_unknown_opcode; req_opcode_unknown |=> !lp_cfg_vld; endproperty
  // Only the steps that need them use these two assumptions, of at most one
  // such packet and of a gap behind a bad header with such an opcode.
  logic req_opcode_unknown_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) req_opcode_unknown_seen <= 1'b0;
    else req_opcode_unknown_seen <= req_opcode_unknown_seen || req_opcode_unknown;
  end
  property p_req_one_unknown_opcode; req_opcode_unknown |-> !req_opcode_unknown_seen; endproperty
  property p_req_bad_unknown_opcode_ends;
    req_header_done && !is_request(req_opcode) && !is_completion(req_opcode)
      |=> !lp_cfg_vld;
  endproperty
  property p_req_source_and_destination;
    req_is_good |-> req_header.srcid == ID_PROTOCOL &&
      req_header.dstid inside {ID_ADAPTER, ID_PHYSICAL};
  endproperty
  property p_req_control_parity;
    req_last |-> control_parity_good(req_header);
  endproperty
  property p_req_data_parity;
    req_last |-> data_parity_good(req_header, req_data);
  endproperty
  property p_req_upper_data_zero;
    req_is_good && !is_64_bit(req_opcode) |-> req_data[63:32] == '0;
  endproperty

  // The one outstanding request with the tracked tag
  logic tracked_req_pending;
  header_t tracked_req_header;
  wire tracked_req_sent = req_is_good && req_header.tag == tracked_tag;
  wire tracked_completion_received = completion_last &&
      completion_header.tag == tracked_tag;
  wire final_completion_received = tracked_completion_received &&
      completion_status != CPL_STALL;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tracked_req_pending <= 1'b0;
      tracked_req_header <= '0;
    end else begin
      tracked_req_pending <= tracked_req_sent ||
          tracked_req_pending && !final_completion_received;
      if (tracked_req_sent) tracked_req_header <= req_header;
    end
  end
  property p_req_tag_not_pending; tracked_req_sent |->
      !tracked_req_pending; endproperty

  // All tags at once, for logic that counts the outstanding requests
  localparam int TAG_COUNT = 32;
  logic [TAG_COUNT-1:0] tags_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tags_pending <= '0;
    end else begin
      if (completion_last && completion_status != CPL_STALL) begin
        tags_pending[completion_header.tag] <= 1'b0;
      end
      if (req_is_good) tags_pending[req_header.tag] <= 1'b1;
    end
  end
  property p_req_every_tag_not_pending;
    req_is_good |-> !tags_pending[req_header.tag];
  endproperty

  /////////////////
  // Completions //
  /////////////////
  property p_completion_low_in_reset;
    from_rst |-> !pl_cfg_vld && pl_cfg == '0 && !pl_cfg_crd;
  endproperty
  property p_completion_phases_without_gap; completion_in_progress |->
      pl_cfg_vld; endproperty
  property p_completion_opcode; completion_first |->
      is_completion(completion_opcode); endproperty
  property p_completion_upper_data_zero;
    completion_last && completion_opcode == CPL_DATA_32 |->
        completion_data[63:32] == '0;
  endproperty

  assume_fdi_config_tracked_tag_stable: assume property (disable iff (1'b0)
    $stable(tracked_tag));

  if (PROTOCOL_IS_DUT) begin : g_protocol
    assert_fdi_config_req_low_in_reset: assert property (
        disable iff (1'b0) p_req_low_in_reset
    );

    // Adapter sends no requests, so there is never a credit to return, and
    // none is returned after reset
    assert_fdi_config_no_credit_from_protocol_layer: assert property (
        !lp_cfg_crd
    );
    if (SENDS_REQUESTS) begin : g_requests
      assert_fdi_config_req_phases_without_gap: assert property (
          p_req_phases_without_gap
      );

      assert_fdi_config_req_opcode_is_request: assert property (
          p_req_opcode_is_request
      );

      assert_fdi_config_req_source_and_destination: assert property (
          p_req_source_and_destination
      );

      assert_fdi_config_req_control_parity: assert property (
          p_req_control_parity
      );

      assert_fdi_config_req_data_parity: assert property (p_req_data_parity);

      assert_fdi_config_req_upper_data_zero: assert property (
          p_req_upper_data_zero
      );

      assert_fdi_config_req_tag_not_pending: assert property (
          p_req_tag_not_pending
      );

      assert_fdi_config_req_every_tag_not_pending: assert property (
          p_req_every_tag_not_pending
      );

      assert_fdi_config_req_has_credit: assert property (p_req_has_credit);

      // Adapter does not rely on this, but this Protocol Layer guarantees
      // it
      assert_fdi_config_req_reserved_bits_zero: assert property (
          req_last |-> req_header.rsvd_60_59 == '0 && !req_header.cr &&
            req_header.rsvd_28_27 == '0 && req_header.rsvd_13_6 == '0
      );

      assert_fdi_config_req_address_aligned: assert property (
          req_last |-> req_header.addr[1:0] == '0 &&
            (is_64_bit(req_opcode) ? !req_header.addr[2]
                                   : req_header.be[7:4] == '0)
      );

      assert_fdi_config_req_locator_defined: assert property (
          req_last |->
            (is_memory(req_opcode) -> req_header.addr[23:20] == SHADOWED ||
               req_header.addr[23:20] <= LAST_MEMORY_LOCATOR) &&
            (is_config(req_opcode) -> req_header.addr[19:12] == '0 &&
               req_header.addr[23:20] inside {LINK_DVSEC, SHADOWED})
      );
    end else begin : g_no_requests
      assert_fdi_config_no_req_without_register_port: assert property (
          !lp_cfg_vld
      );

      // Register port is unconnected. A request takes a credit when it
      // starts, so none of the Adapter's credits is ever used.
      assert_fdi_config_no_credit_used_without_register_port: assert property (
          !req_first
      );
    end

    assume_fdi_config_completion_low_in_reset: assume property (
        disable iff (1'b0) p_completion_low_in_reset
    );

    assume_fdi_config_completion_phases_without_gap: assume property (
        p_completion_phases_without_gap
    );

    assume_fdi_config_completion_opcode: assume property (p_completion_opcode);

    assume_fdi_config_completion_upper_data_zero: assume property (
        p_completion_upper_data_zero
    );
    // The rest is not assumed. The Protocol Layer has to detect bad parity and
    // to drop a completion for which no request is pending.
  end else begin : g_adapter
    assume_fdi_config_req_low_in_reset: assume property (
        disable iff (1'b0) p_req_low_in_reset
    );

    assume_fdi_config_no_credit_from_protocol_layer: assume property (
        !lp_cfg_crd
    );

    assume_fdi_config_req_phases_without_gap: assume property (
        p_req_phases_without_gap
    );

    // "currently only Register Access requests and completions are permitted on
    // the FDI sideband", and the Adapter sends the Protocol Layer no requests.
    // The ids aren't assumed, as an undefined one has to be refused.
    assume_fdi_config_req_opcode_is_request: assume property (p_req_good_opcode);

    assume_fdi_config_gap_after_unknown_opcode: assume property (p_gap_after_unknown_opcode);

    assume_fdi_config_req_one_unknown_opcode: assume property (p_req_one_unknown_opcode);

    assume_fdi_config_req_bad_unknown_opcode_ends: assume property (p_req_bad_unknown_opcode_ends);

    assume_fdi_config_req_upper_data_zero: assume property (p_req_upper_data_zero);

    assume_fdi_config_req_tag_not_pending: assume property (p_req_tag_not_pending);

    assume_fdi_config_req_every_tag_not_pending: assume property (p_req_every_tag_not_pending);

    assume_fdi_config_req_has_credit: assume property (p_req_has_credit);

    assert_fdi_config_completion_low_in_reset: assert property (
        disable iff (1'b0) p_completion_low_in_reset
    );

    assert_fdi_config_completion_phases_without_gap: assert property (
        p_completion_phases_without_gap
    );

    assert_fdi_config_completion_opcode: assert property (p_completion_opcode);

    assert_fdi_config_completion_upper_data_zero: assert property (
        p_completion_upper_data_zero
    );

    assert_fdi_config_completion_control_parity: assert property (
        completion_last |-> control_parity_good(completion_header)
    );

    assert_fdi_config_completion_data_parity: assert property (
        completion_last |-> data_parity_good(completion_header, completion_data)
    );

    assert_fdi_config_completion_reserved_bits_zero: assert property (
        completion_last |->
            completion_header.rsvd_60_59 == '0 && !completion_header.cr &&
          completion_header.addr[23:3] == '0 && completion_header.srcid == '0 &&
          completion_header.dstid == '0 && completion_header.rsvd_28_27 == '0 &&
          completion_header.rsvd_13_6 == '0
    );

    assert_fdi_config_completion_status_defined: assert property (
        completion_last |->
            completion_status inside {CPL_SUCCESS, CPL_UNSUPPORTED, CPL_ABORT,
                                        CPL_STALL}
    );

    // One final completion for each request, with its tag and byte enables
    assert_fdi_config_completion_only_for_pending_req: assert property (
        tracked_completion_received |-> tracked_req_pending
    );

    assert_fdi_config_completion_eventually: assert property (
        tracked_req_pending && completer_is_live |->
            s_eventually final_completion_received
    );

    assert_fdi_config_completion_byte_enables_match_req: assert property (
        tracked_completion_received |->
            completion_header.be == tracked_req_header.be
    );

    assert_fdi_config_completion_length_matches_req: assert property (
        tracked_completion_received && completion_status == CPL_SUCCESS |->
          completion_opcode == (is_write(tracked_req_header.opcode) ?
              CPL_NO_DATA :
            is_64_bit(tracked_req_header.opcode) ? CPL_DATA_64 : CPL_DATA_32)
    );

    // Refusal carries the header of the request as data, but a refusal for a
    // timed-out request carries no data
    assert_fdi_config_refusal_returns_req_header: assert property (
        tracked_completion_received &&
            completion_status inside {CPL_UNSUPPORTED, CPL_ABORT} |->
          completion_opcode == CPL_DATA_64 &&
              completion_data == tracked_req_header ||
          completion_opcode == CPL_NO_DATA &&
              completion_status == CPL_UNSUPPORTED
    );

    // Poisoned requests and reserved locators are always refused
    assert_fdi_config_invalid_req_unsupported: assert property (
        final_completion_received && (tracked_req_header.ep ||
          is_memory(tracked_req_header.opcode) &&
              tracked_req_header.addr[23:20] inside
            {[LAST_MEMORY_LOCATOR + 4'h1 : SHADOWED - 4'h1]} ||
          is_config(tracked_req_header.opcode) && !(tracked_req_header.addr[23:20]
            inside {LINK_DVSEC, SHADOWED})) |->
                completion_status == CPL_UNSUPPORTED
    );

    assert_fdi_config_credit_only_for_accepted_req: assert property (
        p_credit_only_for_accepted_req
    );

    assert_fdi_config_credit_returned_eventually: assert property (
        p_credit_returned_eventually
    );
  end

  if (!PROTOCOL_IS_DUT || SENDS_REQUESTS) begin : g_request_covers
    cover_fdi_config_req_completed: cover property (
        tracked_req_pending && final_completion_received
    );

    cover_fdi_config_second_req_completed: cover property (
        final_completion_received ##[1:$] tracked_req_sent
            ##[1:$] final_completion_received
    );

    cover_fdi_config_no_credit_available: cover property (
        credits_pending == COUNT_WIDTH'(CREDITS)
    );
  end

  cover_fdi_config_completions_back_to_back: cover property (
      completion_last && completion_opcode == CPL_DATA_64 ##1 completion_first
  );

endmodule
