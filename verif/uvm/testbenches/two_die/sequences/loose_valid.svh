// Stops driving Valid after the pattern of MBINIT.REPAIRVAL, as the spec
// requires of a die while it sends nothing there. The wire then has an
// undefined level, and the postamble of the clock still samples it.
class loose_valid extends uvm_object;
  localparam string   LEAVES    = "MBINIT.REPAIRVAL done resp";
  localparam int      FRAMES    = 128;
  localparam int      FRAME_UI  = 8;
  localparam realtime UI        = 250ps;
  localparam realtime LOOK_TIME = 1ns;

  ucie_env_cfg cfg;

  // Valid stays undriven until the next pattern starts. The spec requires Valid
  // to be low by then, so this exceeds what a remote may do.
  bit          until_pattern;

  local int unsigned edges [NUM_DIES];

  `uvm_object_utils(loose_valid)

  function new(string name = "");
    super.new(name);
  endfunction

  // Applies in each training from this call on
  task run(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    forever begin
      realtime start;
      while (cfg.log[die].state() != LtsmStateRepairVal) #(LOOK_TIME);
      start = $realtime;
      repeat (FRAMES) @(posedge link_vif.tx_valid);
      #(FRAME_UI * UI);
      link_vif.loose_valid = 1;
      fork begin
        fork
          forever @(link_vif.tx_clk_p) edges[die]++;
          if (until_pattern) @(posedge link_vif.tx_valid);
          else wait_until_left(die, start);
        join_any
        disable fork;
      end join
      link_vif.loose_valid = 0;
      while (cfg.log[die].state() == LtsmStateRepairVal) #(LOOK_TIME);
    end
  endtask

  // Die has completed the state once both answers have been sent
  local task wait_until_left(int die, realtime start);
    foreach (cfg.log[i])
      while (!cfg.log[i].sent_since(LEAVES, start)) #(LOOK_TIME);
  endtask

  function void check();
    foreach (edges[i]) begin
      string sender_name = ucie_env_cfg::die_name(i);
      `uvm_info("valid_undriven", $sformatf(
        "%s sent %0d clock edges with Valid undriven", sender_name, edges[i]), UVM_LOW)
      if (edges[i] == 0)
        `uvm_error("loose_valid_case", {"expected clock edges of ", sender_name,
                                   " while Valid isn't driven, actual none"})
    end
  endfunction
endclass
