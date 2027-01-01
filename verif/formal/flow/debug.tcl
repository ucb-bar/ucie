# Loads a target for `make debug` and leaves Jasper open, without a proof.
# Jasper runs a file given with -tcl line by line, where a return has no effect,
# so formal.tcl is sourced here.
source $env(VERIF_ROOT)/formal/flow/formal.tcl
