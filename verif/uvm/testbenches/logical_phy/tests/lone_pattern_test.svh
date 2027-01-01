// Remote's sideband starts irregularly. Single patterns are sent with other
// content between them, which isn't a valid start of a link, and the correct
// patterns follow
class lone_pattern_test extends link_up_test;
  localparam int unsigned STARTS = 4;
  localparam int unsigned LONE_PATTERNS_MOST = 5;

  `uvm_component_utils(lone_pattern_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    cfg.remote.single_patterns = $urandom_range(LONE_PATTERNS_MOST, 1);
    super.run_stimulus();
    repeat (STARTS) begin
      end_link();
      cfg.remote.single_patterns = $urandom_range(LONE_PATTERNS_MOST, 1);
      bring_up_link();
      exchange_data();
    end
  endtask
endclass
