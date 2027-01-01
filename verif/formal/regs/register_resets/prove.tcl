# Layers are left out, so their status outputs are assumed constant and only
# the registers can change a read value
set bridge controller.ucieDigital_regBridge
foreach pin [get_design_info -instance $bridge -list output] {
  if {[string match *sidebandRegTarget_req* $pin]} { continue }
  assume -name assume_register_reset_status_stable_[incr n] \
    "@(posedge clk) ##1 \$stable($bridge.$pin)"
}
prove -property [get_property_list -include {type {assert cover}}] \
  -time_limit 30m
