// Request of software to the remote can't leave, as the PHY withholds every
// credit. Often software resets the link as the time of the request ends, with
// RDI in Active. In other rounds the request leaves late, and its answer
// arrives as the next request waits without a credit
class adapter_starved_mailbox_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned ACCESSES_AFTER = 2;

  // Position of the reset relative to the end of the request's time
  typedef enum int {ResetNone, ResetEndsBefore, ResetLastsThrough, ResetBeginsAtEnd,
                ResetBeginsAfter, ResetAnsweredLate} reset_e;

  localparam int unsigned AROUND_LEAST = 10;
  localparam int unsigned AROUND_MOST = 60;

  // Clocks before and after the one in which the time ends
  localparam int unsigned SAME_MOMENT = 6;

  // For a request to leave once there is a credit
  localparam int unsigned SENDING_CLOCKS = 100;

  // Set by the test
  int unsigned timeout_cycles;

  // Clocks from the start of an access until its trigger
  int unsigned clocks_to_trigger;

  local reset_e position;
  local int unsigned usual_silence;
  local random_delay usual_delay;

  `uvm_object_utils(adapter_starved_mailbox_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    repeat (ROUNDS) begin
      settle();
      phy.withholds_credits = 1;
      while (p_sequencer.rdi_sequencer.link.credits_owed < phy.lower_config_credits)
        send_good_access();
      starve();
      get_late_answer();
      repeat (ACCESSES_AFTER) send_good_access();
    end
    settle();
  endtask

  local task starve();
    int unsigned lead = $urandom_range(AROUND_MOST, AROUND_LEAST);
    int unsigned tail = $urandom_range(AROUND_MOST, AROUND_LEAST);

    // Clocks around the end of the time are the important ones
    if (!std::randomize(position) with {
          position dist {[ResetNone:ResetLastsThrough] := 1, ResetBeginsAfter := 1,
                         [ResetBeginsAtEnd:ResetBeginsAtEnd] := 4,
                         ResetAnsweredLate := 4};
        }) `uvm_fatal("randomize", "position")
    if (position inside {ResetBeginsAtEnd, ResetAnsweredLate})
      lead = 0;
    `uvm_info("starved", $sformatf("%s, %0d clocks before, %0d after",
                                   position.name(), lead, tail), UVM_MEDIUM)
    fork
      send_good_access();
      begin
        wait_clocks(clocks_to_trigger);
        if (lead != 0) wait_clocks(timeout_cycles - lead);
        else wait_clocks(timeout_cycles - SAME_MOMENT +
                         $urandom_range(2 * SAME_MOMENT));
        case (position)
          ResetEndsBefore:   reset_link($urandom_range(lead - 1, 1));
          ResetLastsThrough: reset_link(lead + tail);
          ResetBeginsAtEnd:  reset_link(tail);
          ResetAnsweredLate: delay_answers();
          ResetBeginsAfter:  begin
            wait_clocks(lead);
            reset_link(tail);
          end
          default: wait_clocks(lead + tail);
        endcase
        p_sequencer.rdi_sequencer.cfg.withholds_credits = 0;
      end
    join
    `uvm_info("starved", "ended", UVM_MEDIUM)
  endtask

  // Answer to the late request arrives in the middle of the next one's time
  local function void delay_answers();
    sideband_config remote = p_sequencer.remote_sequencer.cfg;
    usual_silence = remote.silent_percent;
    usual_delay = remote.access_delay;
    remote.silent_percent = 0;
    remote.access_delay = random_delay::type_id::create("access_delay");
    remote.access_delay.set_range(timeout_cycles / 4, timeout_cycles / 2);
  endfunction

  local task get_late_answer();
    sideband_config remote = p_sequencer.remote_sequencer.cfg;
    if (position != ResetAnsweredLate) return;
    wait_clocks(SENDING_CLOCKS);

    // Its answer is too late as well. Without one its tag would stay in use
    remote.access_delay.set_range(timeout_cycles + SENDING_CLOCKS,
                                  2 * timeout_cycles);
    send_good_access();
    remote.silent_percent = usual_silence;
    remote.access_delay = usual_delay;
  endtask
endclass
