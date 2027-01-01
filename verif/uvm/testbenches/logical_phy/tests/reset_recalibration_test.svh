// Software ends a recalibration, and the design is reset before its request for
// that is sent, or the local Adapter ends the link there. The next link must
// not contain any state of the old flow, so the design must not request its end
// there
class reset_recalibration_test extends cut_recalibration_test;
  // Shorter than the time from the write of software to the last bit of the
  // request
  localparam int unsigned EARLY_NS_MOST = 90;

  local int unsigned turn;

  `uvm_component_utils(reset_recalibration_test)

  covergroup ends with function sample(bit is_reset, bit is_out);
    option.per_instance = 1;
    option.comment = "RECAL-03, the link ends before the design ends the flow";
    by_reset: coverpoint is_reset;
    was_out: coverpoint is_out;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ends = new();
  endfunction

  protected virtual task remove_remote();
    bit is_reset = turn++ % 2 == 0;
    realtime ended_at;
    #($urandom_range(EARLY_NS_MOST) * 1ns);
    ended_at = $realtime;
    ends.sample(is_reset,
                sideband_cuts.last.message == SidebandMsgRecalTrackPatternDoneReq &&
                sideband_cuts.last.direction == SidebandDirectionToRemote &&
                sideband_cuts.last_end <= ended_at);
    if (is_reset) begin
      env.remote.power.cut_now();
      sideband_cuts.cuts[SidebandDirectionFromRemote] = 1;
      sideband_cuts.cuts[SidebandDirectionToRemote] = 1;
      testbench_clock_vif.apply_reset($urandom_range(RESET_CLOCKS_MOST, RESET_CLOCKS_LEAST));
      if ($urandom_range(1)) start_training();
    end else end_link();
    bring_up_link();
  endtask
endclass
