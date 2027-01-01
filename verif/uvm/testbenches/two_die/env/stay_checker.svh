// Measures each stay of one die in RESET and of its RDI in LinkError. Neither
// may be shorter than the value that software has set in place of the spec's 4
// ms and 16 ms, so that clocks can settle and the remote reaches its own
// timeout. Every entry begins a new stay. Only an RDI that goes to LinkError
// takes the training out of RESET earlier, and only into TRAINERROR.
class stay_checker extends uvm_component;
  localparam realtime CYCLE = 1250ps;

  // Both dies' clocks may be off by the reference's 300 ppm and the chip
  // clock's 100 ppm
  localparam real     FAST  = 1.0 - 400.0e-6;

  ucie_env_cfg       cfg;
  virtual phy_log_if phy_log_vif;
  int                die;

  local int unsigned stays [string];
  local int unsigned asked [string];
  local real         least [string];
  local int unsigned cut;

  `uvm_component_utils(stay_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    fork
      forever stay_in_reset();
      forever stay_in_error();
    join
  endtask

  local task stay_in_reset();
    realtime start;
    wait (phy_log_vif.reset === 1'b0 && phy_log_vif.ltsm_state === 5'(LtsmStateReset));
    start = $realtime;
    wait (phy_log_vif.reset !== 1'b0 || phy_log_vif.ltsm_state !== 5'(LtsmStateReset));
    if (phy_log_vif.reset !== 1'b0) return;
    if (phy_log_vif.ltsm_state === 5'(LtsmStateTrainError)) begin
      cut++;
      if (phy_log_vif.rdi_state !== FdiStateLinkError)
        `uvm_error("stay_cut", $sformatf(
          "expected TRAINERROR after RESET for LinkError only, RDI is in 0x%0h",
          phy_log_vif.rdi_state))
      return;
    end
    judge("RESET", start, cfg.reset_cycles_of(die), 0);
  endtask

  local task stay_in_error();
    realtime start;
    bit      early;
    wait (phy_log_vif.reset === 1'b0 && phy_log_vif.rdi_state === FdiStateLinkError);
    start = $realtime;
    while (phy_log_vif.reset === 1'b0 && phy_log_vif.rdi_state === FdiStateLinkError) begin
      early |= phy_log_vif.rdi_request === FdiStateActive &&
               $realtime - start < cfg.link_error_cycles * CYCLE / 2;
      @(phy_log_vif.reset or phy_log_vif.rdi_state or phy_log_vif.rdi_request);
    end
    if (phy_log_vif.reset !== 1'b0) return;
    judge("LinkError", start, cfg.link_error_cycles, early);
  endtask

  local function void judge(
    string name, realtime start, int unsigned cycles, bit early
  );
    real lasted = ($realtime - start) / CYCLE;
    if (!stays.exists(name)) begin
      stays[name] = 0;
      asked[name] = 0;
      least[name] = lasted;
    end
    stays[name]++;
    asked[name] += early;
    if (lasted < least[name]) least[name] = lasted;
    if (lasted < cycles * FAST)
      `uvm_error("stay_short", $sformatf(
        "expected %0d cycles in %s at least, actual %0.1f", cycles, name, lasted))
  endfunction

  // Returns the number of stays in LinkError with a request for Active in their
  // first half
  function int unsigned asked_early();
    return asked.exists("LinkError") ? asked["LinkError"] : 0;
  endfunction

  function void report_phase(uvm_phase phase);
    foreach (stays[name])
      `uvm_info("state_stays", $sformatf(
        {"%0d stays in %s, %0.1f cycles at the least, Active requested early ",
         "in %0d"}, stays[name], name, least[name], asked[name]), UVM_LOW)
    if (cut > 0)
      `uvm_info("state_stays", $sformatf("%0d stays in RESET cut short by LinkError",
        cut), UVM_LOW)
  endfunction
endclass
