// Speed and the width that a Lower Layer reports. "The Upper Layer must
// only consider" each of them in some states, so they change at random in the
// others.
class layer_speed_pins extends uvm_object;
  localparam int unsigned CHANGE_PERCENT = 10;

  // Encodings of 32 GT/s and x16
  localparam bit [2:0] FASTEST = 3'b101;
  localparam bit [2:0] WIDEST = 3'b010;

  link_speed_s shown;

  // Mode in the last Active state, and the width after the last training
  // from Reset
  local bit [2:0] last_mode;
  local bit [2:0] start_width;

  `uvm_object_utils(layer_speed_pins)

  function new(string name = "");
    super.new(name);
    shown = '0;
  endfunction

  // Maximum "can only change while" the interface "is in Reset state"
  function void step(logic [3:0] from, logic [3:0] to,
                     bit [2:0] fastest = FASTEST);
    if (from === StatusReset && to === StatusReset &&
        happens(CHANGE_PERCENT)) shown.maximum = $urandom();
    if (is_active(to)) begin
      last_mode = shown.mode;
      if (from === StatusReset) start_width = shown.width;
    end else if (to === StatusRetrain) begin
      // Only a training from Reset may increase the speed. A Retrain may
      // restore the width of that training.
      if (happens(CHANGE_PERCENT)) draw(last_mode, start_width);
    end else if (happens(CHANGE_PERCENT) ||
                 to === StatusReset &&
                 (from !== StatusReset || shown.mode > fastest))
      draw(fastest, WIDEST);
  endfunction

  local function void draw(bit [2:0] fastest, bit [2:0] widest);
    shown.mode = $urandom_range(int'(fastest));
    shown.width = $urandom_range(int'(widest));
  endfunction

  // For a Lower Layer that forwards the speed and the width of the layer below
  function void follow(logic [3:0] from, logic [3:0] to, link_speed_s speed);
    if (from === StatusReset && to === StatusReset)
      shown.maximum = speed.maximum;
    shown.mode = speed.mode;
    shown.width = speed.width;
  endfunction
endclass
