source $verif_root/formal/protocollayer/config_and_status_waivers.tcl

# Separate crossing from the transmitter answers the stall
cov_waive_no_reader toggle SettledLevel {"dut\.stallBlock\.io_settled} \
  "The parent module doesn't read this flag"
