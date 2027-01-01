# Helper for the waiting time of a request is proven first, as the rules
# depend on it
prove -property [get_property_list -include {type assert name *_inv.*}] \
  -engine_mode {Hp Ht N Mp B} -time_limit 20m
prove -all -with_proven -engine_mode {Hp Ht N Mp B} -time_limit 40m
