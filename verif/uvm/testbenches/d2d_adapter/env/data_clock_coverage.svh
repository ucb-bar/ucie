// Coverage of the data clock rates in each state of the link
class data_clock_coverage extends uvm_component implements adapter_watcher;
  adapter_env_config cfg;
  adapter_link_state link;

  `uvm_component_utils(data_clock_coverage)

  covergroup rates with function sample(int unsigned transmit_percent,
                                        int unsigned receive_percent);
    option.per_instance = 1;
    option.comment = 
        "period of each data clock in percent of the control clock";
    transmit: coverpoint transmit_percent {
      bins fast = {[25:74]};
      bins near_below = {[75:99]};
      bins same = {100};
      bins near_above = {[101:150]};
      bins slow = {[151:399]};
      bins slowest = {[400:700]};
    }
    receive: coverpoint receive_percent {
      bins fast = {[25:74]};
      bins near_below = {[75:99]};
      bins same = {100};
      bins near_above = {[101:150]};
      bins slow = {[151:399]};
      bins slowest = {[400:700]};
    }
    forwarded: coverpoint cfg.parks_receive_clock {
      bins free_running = {0};
      bins gated = {1};
    }
    late_edges: coverpoint cfg.data_clocks.late_percent {
      bins never = {0};
      bins sometimes = {[1:100]};
    }
    rdi: coverpoint link.rdi {
      bins states[] = {StatusReset, StatusActive, StatusRetrain,
                       StatusLinkReset, StatusDisabled, StatusLinkError};
    }
    transmit_in_state: cross transmit, rdi;
    receive_in_state: cross receive, forwarded, rdi;
    late_in_state: cross late_edges, rdi;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rates = new();
  endfunction

  local function int unsigned percent_of_control(realtime period);
    int unsigned percent = int'(period * 100 / cfg.clock_period);
    if (!(percent inside {[25:700]}))
      `uvm_error("clock_ratio", $sformatf(
          "expected a period of 25 to 700 percent of the control clock, actual %0d",
          percent))
    return percent;
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (cfg.m_rdi_agent_cfg.has_separate_clocks)
      rates.sample(percent_of_control(cfg.data_clocks.transmit_period),
                   percent_of_control(cfg.data_clocks.receive_period));
  endfunction

  virtual function void restart();
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
  endfunction

  virtual function void note_rdi_event(layer_event item);
  endfunction

  virtual function void note_fdi_event(layer_event item);
  endfunction

  virtual function void note_message(sideband_packet packet);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
  endfunction

  virtual function void note_rdi_word(layer_flit word);
  endfunction

  virtual function void note_fdi_word(layer_flit word);
  endfunction
endclass
