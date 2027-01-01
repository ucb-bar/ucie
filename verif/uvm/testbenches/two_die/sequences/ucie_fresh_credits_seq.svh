// Restores the initial credit counts of one die's stream engine. A controller
// reset doesn't change the counts, and a word with credits that was in flight
// is lost in it. Each time the other die may then send fewer words, until
// traffic is blocked permanently. Both dies need this, with no TileLink request
// pending on either.
class ucie_fresh_credits_seq extends ucie_sw_seq;
  localparam string SWITCH = "creditFlowEnable";

  `uvm_object_utils(ucie_fresh_credits_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    write_word(SWITCH, 0);
    write_word(SWITCH, 1);
  endtask
endclass
