// Optional FIR performance counters.  The event inputs are sampled on the
// rising edge; clear_status takes priority over all counter events.
`default_nettype none
module FirPerfCounter (
    input logic         Clk,
    input logic         ResetN,
    input logic         ClearStatus,

    input logic         AcceptedEvent,
    input logic         ProducedEvent,
    input logic         ActiveEvent,
    input logic         OutputStallEvent,
    input logic         SaturationEvent,

    output logic [31:0] AcceptedCount,
    output logic [31:0] ProducedCount,
    output logic [31:0] ActiveCycles,
    output logic [31:0] OutputStallCycles,
    output logic [31:0] SaturationCount
);
    function automatic logic [31:0] SatInc32(input logic [31:0] Value);
        if (Value == 32'hffff_ffff) SatInc32 = Value;
        else SatInc32 = Value + 32'd1;
    endfunction

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            AcceptedCount      <= 32'd0;
            ProducedCount      <= 32'd0;
            ActiveCycles       <= 32'd0;
            OutputStallCycles <= 32'd0;
            SaturationCount    <= 32'd0;
        end else if (ClearStatus) begin
            AcceptedCount      <= 32'd0;
            ProducedCount      <= 32'd0;
            ActiveCycles       <= 32'd0;
            OutputStallCycles <= 32'd0;
            SaturationCount    <= 32'd0;
        end else begin
            if (AcceptedEvent)
                AcceptedCount <= SatInc32(AcceptedCount);
            if (ProducedEvent)
                ProducedCount <= SatInc32(ProducedCount);
            if (ActiveEvent)
                ActiveCycles <= SatInc32(ActiveCycles);
            if (OutputStallEvent)
                OutputStallCycles <= SatInc32(OutputStallCycles);
            if (SaturationEvent)
                SaturationCount <= SatInc32(SaturationCount);
        end
    end
endmodule
`default_nettype wire
