// Remote's Adapter uses registers while the link still trains. The training
// continues until all of them are answered or have waited too long
class training_access_sequence extends adapter_base_sequence;
  // Off where a write could change the behavior of the design
  bit may_write;

  // Longest time that an answer may take
  realtime answer_limit;

  localparam int unsigned ACCESS_PERCENT = 50;
  localparam int unsigned ACCESSES_MOST = 6;
  localparam int unsigned GAP_MOST = 100;

  local layer_link_status link;

  `uvm_object_utils(training_access_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    link = p_sequencer.rdi_sequencer.link;
    forever begin
      link.wait_for_training();
      if (happens(ACCESS_PERCENT) && can_be_answered()) use_registers();
      link.wait_for_training_end();
    end
  endtask

  // Without credits or a clock the Adapter can't answer
  local function bit can_be_answered();
    return !p_sequencer.rdi_sequencer.cfg.withholds_credits &&
           !p_sequencer.rdi_sequencer.cfg.withholds_wake;
  endfunction

  local task use_registers();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    sideband_register_sequence traffic = create_traffic();
    phy.holds_training = 1;
    fork
      begin
        #($urandom_range(GAP_MOST) * 1ns);
        if (link.is_coming_up()) traffic.start(p_sequencer.remote_sequencer, this);
      end
    join_none
    fork begin
      fork
        traffic.wait_for_sequence_state(UVM_FINISHED);
        #(GAP_MOST * 1ns + answer_limit + traffic.accesses * answer_limit);
        link.wait_for_training_end();
      join_any
      disable fork;
    end join
    phy.holds_training = 0;
  endtask

  protected virtual function sideband_register_sequence create_traffic();
    create_traffic = sideband_register_sequence::type_id::create("traffic");
    if (!create_traffic.randomize() with {
          accesses inside {[1:ACCESSES_MOST]};
        }) `uvm_fatal("randomize", "register accesses")
    create_traffic.only_reads = !may_write;
    create_traffic.only_near_offsets = $urandom_range(1);
  endfunction
endclass
