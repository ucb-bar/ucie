# The gate resets the path again with each Retrain, and the numbers are reset
# with each new Link. Both resets are therefore free after the first cycle.
reset -none
assume -bound 1 -name assume_starts_in_reset {rst && number_rst}
