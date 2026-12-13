# Standalone FIR synthesis target; this is not a board pin constraint.
create_clock -name FirClk -period 13.888889 [get_ports Clk]
