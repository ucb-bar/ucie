// Models the registers beside the Adapter. The settings that apply to a whole
// run are fields of this class
class adapter_register_driver extends uvm_driver #(adapter_register_item);
  virtual adapter_register_if adapter_register_vif;

  // The four requests that the remote accepts without an answer, with values on
  // both sides of the threshold
  localparam int unsigned THRESHOLD_USUAL = 4;
  localparam int unsigned THRESHOLD_MOST = 15;

  bit raw_format_enable = 1;
  bit [3:0] access_threshold = choose_threshold();
  bit [TIMEOUT_BITS-1:0] timeout_cycles;

  // RDI as the environment observes it. The Retrain bit stays set until the
  // Retrain has ended or the link has gone down
  layer_link_status phy_link;
  local bit retrain_is_set;
  local adapter_settings_s pulses = '0;

  `uvm_component_utils(adapter_register_driver)

  local static function int unsigned choose_threshold();
    randcase
      1: return THRESHOLD_USUAL;
      1: return $urandom_range(THRESHOLD_USUAL, 1);
      1: return $urandom_range(THRESHOLD_MOST, 1);
    endcase
  endfunction

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    show_settings();
    fork
      end_retrains();
    join_none
    forever begin
      seq_item_port.get_next_item(req);
      `uvm_info("item", req.convert2string(), UVM_HIGH)
      @(adapter_register_vif.driver_cb);
      if (adapter_register_vif.driver_cb.reset === 0) perform(req);
      seq_item_port.item_done();
    end
  endtask

  // Raw Format bit may be written while the link is down
  function void set_raw_format(bit is_enabled);
    raw_format_enable = is_enabled;
    show_settings();
  endfunction

  // Software may write the timeout at any time, with or without open accesses
  virtual function void set_timeout(bit [TIMEOUT_BITS-1:0] clocks);
    timeout_cycles = clocks;
    show_settings();
  endfunction

  virtual function void set_threshold(bit [3:0] threshold);
    access_threshold = threshold;
    show_settings();
  endfunction

  // Registers report a fatal error of their own or of the PHY. If two
  // changes fall on one edge only the last one counts, so the first waits for
  // an edge as well
  task report_fatal_error(int unsigned clocks);
    @(adapter_register_vif.driver_cb);
    pulses.fatal_error = 1;
    show_settings();
    repeat (clocks) @(adapter_register_vif.driver_cb);
    pulses.fatal_error = 0;
    show_settings();
  endtask

  protected function void show_settings();
    adapter_register_vif.driver_cb.settings <= standing_settings() | pulses;
  endfunction

  local task end_retrains();
    bit was_in_retrain;
    forever begin
      @(adapter_register_vif.driver_cb);
      if (!retrain_is_set) was_in_retrain = 0;
      else if (is_link_down(phy_link.status) ||
               was_in_retrain && is_active(phy_link.status)) begin
        retrain_is_set = 0;
        show_settings();
      end else if (phy_link.status == StatusRetrain) was_in_retrain = 1;
    end
  endtask

  protected virtual function adapter_settings_s standing_settings();
    adapter_settings_s settings = '0;
    settings.raw_format_enable = raw_format_enable;
    settings.access_threshold = access_threshold;
    settings.timeout_cycles = timeout_cycles;
    settings.retrain = retrain_is_set;
    return settings;
  endfunction

  protected virtual task perform(adapter_register_item item);
    case (item.operation)
      AdapterRegisterOperationLinkReset:              pulses.link_reset = 1;
      AdapterRegisterOperationRetrain:                retrain_is_set = 1;
      AdapterRegisterOperationReportCorrectableError: pulses.correctable_error = 1;
      default:                                        pulses.nonfatal_error = 1;
    endcase
    show_settings();
    repeat (item.clocks) @(adapter_register_vif.driver_cb);
    pulses = '0;
    show_settings();
  endtask
endclass
