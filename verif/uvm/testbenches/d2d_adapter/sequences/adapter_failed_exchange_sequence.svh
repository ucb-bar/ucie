// One die advertises a capability that the other can't use, so the link must
// not come up. After this is corrected it has to
class adapter_failed_exchange_sequence extends adapter_base_sequence;
  typedef enum int {ObstacleRawFormatOffHere, ObstacleRawFormatOffThere, ObstacleNoStreamingThere,
                ObstacleRetimerThere, ObstacleOnlyStack1There} obstacle_e;

  rand obstacle_e obstacle;

  // Switches the Raw Format bit of the design
  adapter_register_driver registers;

  `uvm_object_utils(adapter_failed_exchange_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    adapter_capabilities_s good = p_sequencer.partner.capabilities;
    `uvm_info("obstacle", obstacle.name(), UVM_LOW)
    case (obstacle)
      ObstacleRawFormatOffHere:  registers.set_raw_format(0);
      ObstacleRawFormatOffThere: p_sequencer.partner.capabilities.raw_format = 0;

      // "PCIe or CXL protocol must not be advertised if Streaming is"
      ObstacleNoStreamingThere: begin
        p_sequencer.partner.capabilities.streaming = 0;
        p_sequencer.partner.capabilities.pcie_flit_mode = $urandom();
        p_sequencer.partner.capabilities.cxl_256b_flit_mode = $urandom();
        p_sequencer.partner.capabilities.flit_mode_68b = 1;
      end
      ObstacleOnlyStack1There: begin
        p_sequencer.partner.capabilities.stack_0 = 0;
        p_sequencer.partner.capabilities.stack_1 = 1;
        p_sequencer.partner.capabilities.multi_protocol = 0;
        p_sequencer.partner.capabilities.enhanced_multi_protocol = 0;
      end
      default: begin
        p_sequencer.partner.capabilities.retimer = 1;
        p_sequencer.partner.capabilities.retimer_credits = $urandom();
        p_sequencer.partner.capabilities.downstream_port = 0;
        p_sequencer.partner.capabilities.upstream_port = 0;
      end
    endcase
    take_link_down();
    fork
      settle();
      begin
        p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
        wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
        p_sequencer.partner.capabilities = good;
        registers.set_raw_format(1);
      end
    join
  endtask
endclass
