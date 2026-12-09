new_project logphy_cdc -projectwdir . -force
read_file -type sourcelist files.f
read_file -type sgdc $::env(CDC_SGDC)
set_option top LogicalPhy
set_option enableSV12 yes
set_option language_mode verilog
set_option allow_module_override yes
current_methodology $::env(SPYGLASS_HOME)/GuideWare/latest/block/rtl_handoff
current_goal cdc/cdc_setup_check -top LogicalPhy
run_goal
current_goal cdc/cdc_verify_struct -top LogicalPhy
run_goal
save_project
exit -force
