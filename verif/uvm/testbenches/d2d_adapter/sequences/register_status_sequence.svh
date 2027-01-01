// Software keeps reading the status registers, and from time to time clears the
// bits that it has read twice, while another sequence creates events on the
// link
class register_status_sequence extends register_base_sequence;
  adapter_base_sequence events;

  // Number of rounds, each with other settings of software
  int unsigned rounds = 1;

  // Off if the late messages of an old link are to be the only ones
  bit reports_errors = 1;

  // Reads the result of the exchange continuously, as a failed one ends soon
  bit watches_exchange;

  rand int unsigned clear_percent;
  constraint clears_some_c { clear_percent inside {0, [10:60]}; }

  // Masks enable no error after a reset
  rand bit escalates;

  local bit is_finished;
  local bit [register_bus_types_pkg::DATA_BITS-1:0] seen[link_register];

  localparam int unsigned PAUSE_MOST = 300;
  localparam int unsigned WATCH_PAUSE_MOST = 30;
  localparam int unsigned ERROR_PAUSE_MOST = 8000;

  `uvm_object_utils(register_status_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    is_finished = 0;
    fork
      begin
        repeat (rounds) begin
          if (escalates) choose_escalation();
          events.start(p_sequencer, this);
          if (!events.randomize()) `uvm_fatal("randomize", "events")
          escalates = 1;
        end
        is_finished = 1;
      end
      while (!is_finished) begin
        #($urandom_range(PAUSE_MOST) * 1ns);
        poll();
      end
      while (!is_finished && watches_exchange) begin
        word_t word;
        #($urandom_range(WATCH_PAUSE_MOST) * 1ns);
        access(0, model.header_log_2.get_address(), word);
      end
      while (!is_finished) begin
        #($urandom_range(ERROR_PAUSE_MOST) * 1ns);
        if (reports_errors && p_sequencer.partner.is_in_active())
          report_remote_error();
      end
    join

    // Last report may have taken the link down once more. After that all of
    // them have settled
    settle();
    poll();
  endtask

  // The remote reports errors that it found, which only software uses
  local task report_remote_error();
    sideband_message_sequence report =
        sideband_message_sequence::type_id::create("report");
    randcase
      1: report.message = SidebandMsgErrMsgCorrectable;
      1: report.message = SidebandMsgErrMsgNonFatal;
      1: report.message = SidebandMsgErrMsgFatal;
    endcase
    report.start(p_sequencer.remote_sequencer, this);
  endtask

  local task poll();
    link_register registers[$] = '{
        model.link_status, model.uncorrectable_status,
        model.correctable_status, model.header_log_2,
        model.advertised_adapter_low, model.advertised_adapter_high,
        model.finalized_adapter_low, model.finalized_adapter_high};
    registers.shuffle();
    foreach (registers[i]) begin
      bit [register_bus_types_pkg::DATA_BITS-1:0] data;
      access(0, registers[i].get_address(), data);
      if (registers[i] == model.header_log_2) continue;
      seen[registers[i]] &= data;
      if (seen[registers[i]] != 0 && happens(clear_percent)) begin
        access(1, registers[i].get_address(), seen[registers[i]]);
        seen.delete(registers[i]);
      end else seen[registers[i]] = data;
    end
  endtask
endclass
