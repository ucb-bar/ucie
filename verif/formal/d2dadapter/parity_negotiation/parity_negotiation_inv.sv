// Proof helpers. The checker has its own count of the time that a request of
// the remote waits. The rules depend on this count being equal to that of the
// design.

module parity_negotiation_inv (
  input logic clk,
  input logic rst
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Queue model of the checker matches the waiting flops of the design
  assert_parity_negotiation_inv_queued_matches_waiting_flops: assert property (
      {ParityNegotiationView.u_fv.req_queued,
       ParityNegotiationView.u_fv.ack_queued,
       ParityNegotiationView.u_fv.nak_queued,
       ParityNegotiationView.u_fv.ack_is_old} ==
      {ParityNegotiationView.dut.waiting,
       ParityNegotiationView.responder.waiting_1,
       ParityNegotiationView.responder.waiting_7,
       ParityNegotiationView.responder.parityAckIsOld}
  );

  // Request that arrives in the same clock as the answer to the one before is
  // answered together with it. Only a remote that breaks the rules sends one.
  assert_parity_negotiation_inv_pending_request_matches_model: assert property (
      ParityNegotiationView.u_fv.remote_kept |->
      ParityNegotiationView.u_fv.owed ==
      ParityNegotiationView.responder.parityReqPending
  );

  assert_parity_negotiation_inv_wait_count_matches_reference: assert property (
      ParityNegotiationView.u_fv.remote_kept |->
      ParityNegotiationView.u_fv.owed_since ==
      ParityNegotiationView.dut.answerWaited
  );

  // Local request is answered before RDI leaves Retrain for Active, so none
  // is open in the next Retrain. A request that is sent while RDI goes down can
  // still count as open until that Link has ended.
  assert_parity_negotiation_inv_open: assert property (
      ParityNegotiationView.dut.open && !ParityNegotiationView.tx_dropped &&
      !ParityNegotiationView.link_over |-> ParityNegotiationView.dut.left &&
      !ParityNegotiationView.dut.decided &&
      ParityNegotiationView.in_retrain
  );

endmodule

bind ParityNegotiationView parity_negotiation_inv u_inv (.*);
