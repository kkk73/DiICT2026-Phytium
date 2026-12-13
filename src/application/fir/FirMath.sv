`default_nettype none

// Shared arithmetic for standalone and channel-aware units. A token advances
// every cycle when unblocked; only active tasks update arithmetic data.
// Inactive tasks keep their token but contribute zero at the segment output.
module FirMath #(
    parameter int unsigned TapCount = 10,
    parameter int unsigned Stages = 8
) (
    input  logic                           Clk,
    input  logic                           ResetN,
    input  logic                           SValid,
    output logic                           SReady,
    input  logic                           SActive,
    input  logic signed [15:0]             Samples [0:TapCount-1],
    input  logic signed [15:0]             Coefficients [0:TapCount-1],
    output logic                           MValid,
    input  logic                           MReady,
    output logic signed [39:0]             MData,
    output logic                           Busy
);
    localparam int unsigned Leaves = 1 << $clog2(TapCount);
    logic [Stages-1:0] Valid;
    logic [Stages-1:0] Active;
    logic             Advance;

    assign Advance = !Valid[Stages-1] || MReady;
    assign SReady  = Advance;
    assign MValid  = Valid[Stages-1];
    assign Busy    = |Valid;
    assign MData   = Active[Stages-1] ? GStage[Stages-1].Data[0] : 40'sd0;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Valid <= '0;
            Active <= '0;
        end else if (Advance) begin
            Valid <= (Valid << 1) | Stages'(SValid);
            Active <= (Active << 1) | Stages'(SValid && SActive);
        end
    end

    generate
        for (genvar Stage = 0; Stage < Stages; Stage++) begin : GStage
            localparam int unsigned Nodes = ((Leaves >> Stage) > 0) ? (Leaves >> Stage) : 1;
            logic signed [39:0] Data [0:Nodes-1];
            for (genvar Node = 0; Node < Nodes; Node++) begin : GNode
                if (Stage == 0) begin : GProduct
                    if (Node < TapCount) begin : GUsed
                        (* use_dsp = "yes" *) wire signed [31:0] Product;
                        // Do not duplicate a clear mux on both operands of
                        // every multiplier. Active tracks the zero contribution.
                        assign Product = Samples[Node] * Coefficients[Node];
                        always_ff @(posedge Clk) begin
                            if (Advance && SValid && SActive)
                                Data[Node] <= {{8{Product[31]}}, Product};
                        end
                    end else begin : GZero
                        assign Data[Node] = 40'sd0;
                    end
                end else if ((Leaves >> (Stage-1)) > 1) begin : GAdd
                    always_ff @(posedge Clk) begin
                        if (Advance && Active[Stage-1])
                            Data[Node] <= GStage[Stage-1].Data[2*Node]
                                        + GStage[Stage-1].Data[2*Node+1];
                    end
                end else begin : GAlign
                    always_ff @(posedge Clk) begin
                        if (Advance && Active[Stage-1])
                            Data[Node] <= GStage[Stage-1].Data[0];
                    end
                end
            end
        end
    endgenerate
`ifndef SYNTHESIS
    initial begin
        assert (Stages >= 1+$clog2(TapCount))
            else $fatal(1, "FIR pipeline has fewer stages than the multiplier and adder tree");
    end
`endif
endmodule

`default_nettype wire
