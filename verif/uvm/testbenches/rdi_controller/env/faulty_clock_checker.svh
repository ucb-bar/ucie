// Clock checker with an injected fault. It misses the handshake of a training
// that ended before the block requested the clock
class faulty_clock_checker extends layer_clock_checker;
  int unsigned moments;

  local bit is_owed;
  local bit is_hidden;
  local bit was_asked;

  `uvm_component_utils(faulty_clock_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    bit was_hidden = is_hidden;
    bit rises = now.pl_clk_req && !past.pl_clk_req;
    if (now.pl_phyinrecenter && !past.pl_phyinrecenter) was_asked = 0;
    was_asked |= rises;
    if (!now.pl_phyinrecenter && past.pl_phyinrecenter) is_owed = !was_asked;
    if (is_owed && rises) begin
      is_owed = 0;
      is_hidden = 1;
      moments++;
    end
    if (is_hidden && !now.pl_clk_req && !now.lp_clk_ack) is_hidden = 0;
    if (was_hidden) hide(past);
    if (is_hidden) hide(now);
    super.check_clock(past, now);
  endfunction

  local function void hide(ref layer_pins_s pins);
    pins.pl_clk_req = 0;
    pins.lp_clk_ack = 0;
  endfunction
endclass
