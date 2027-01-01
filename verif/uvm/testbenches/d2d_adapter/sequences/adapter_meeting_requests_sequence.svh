// Protocol Layer and the remote use all of their credits at once. As both
// share the path to the registers, a request of the remote may have to wait for
// a clock, and the next one arrives right behind it
class adapter_meeting_requests_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 200;
  localparam int unsigned REQUESTS_LEAST = 4;
  localparam int unsigned REQUESTS_MOST = 12;

  // Set by the test for a design with registers of its own
  bit writes_no_register;

  `uvm_object_utils(adapter_meeting_requests_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      fork
        send_requests(p_sequencer.remote_sequencer);
        send_requests(p_sequencer.software_sequencer);
      join
    end
    settle();
  endtask

  local task send_requests(sideband_sequencer side);
    dense_request_sequence requests =
        dense_request_sequence::type_id::create("requests");
    if (!requests.randomize() with {
          disable soft accesses;
          accesses inside {[REQUESTS_LEAST:REQUESTS_MOST]};
        }) `uvm_fatal("randomize", "register requests")
    requests.writes_no_register = writes_no_register;
    requests.start(side, this);
  endtask
endclass
