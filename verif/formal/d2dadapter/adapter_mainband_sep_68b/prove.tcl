# retry_tx checks the replayed rows and their hold, so the memory of the buffer
# is cut here
stopat dut.retryTx.buffer_ext.R0_data
# link_parity proves when parity is due and wrong
stopat dut.parityTx.isParity dut.parityRx.isParity dut.parityRx.io_errors
# AM would otherwise start more jobs
set_proofgrid_per_engine_max_jobs 1
# Helpers for the crossings are proven first, as every rule depends on them
set names $target_dir/adapter_mainband_sep68b_inv.sv
source $target_dir/../adapter_mainband_sep/steps.tcl
set engines {Hp Mp AM}
# Occurrence of turns follows from the clocks alone
prove -property [get_property_list -include {name *_synchronizers_flip_eventually type assert}] \
  -engine_mode {N} -time_limit 20m
# Rules follow from the helpers in a few steps, and the rest is proven after
# them
source $verif_root/formal/flow/in_steps.tcl
in_steps [get_property_list -include {type assert}] 4
prove -property [get_property_list -include {type assert}] \
  -with_proven -engine_mode $engines -time_limit 120m
source $target_dir/../adapter_mainband_sep/reach_covers.tcl
