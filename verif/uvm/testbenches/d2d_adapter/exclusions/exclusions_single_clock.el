CHECKSUM: "1547704373 2493379347"
covergroup adapter_test_pkg::data_clock_coverage::rates
	coveritem transmit
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins fast
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins near_below
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins same
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins near_above
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins slow
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins slowest
	coveritem receive
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins fast
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins near_below
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins same
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins near_above
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins slow
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins slowest
	coveritem forwarded
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins free_running
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins gated
	coveritem late_edges
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins never
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins sometimes
	coveritem rdi
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins states_c
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins states_9
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins states_b
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins states_1
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins states_0
		ANNOTATION: "Needs a mainband with clocks of its own. The Adapter of this testbench has one clock for all"
		bins states_a
