`default_nettype none

// Join five signed partial sums without intermediate quantization. Three
// extra bits preserve the exact sum even for arbitrary full-range inputs.
module FirSum (
    input  logic                           Clk,
    input  logic                           ResetN,
    input  logic                           SValid,
    output logic                           SReady,
    input  logic signed [39:0]             PartialData [0:4],
    output logic                           MValid,
    input  logic                           MReady,
    output logic signed [42:0]             MData,
    output logic                           Busy
);
    logic               [2:0]  Valid;
    logic                      Advance;
    logic signed        [42:0] Pair0, Pair1, Pair2;
    logic signed        [42:0] Half0, Half1;
    logic signed        [42:0] Total;

    assign Advance = !Valid[2] || MReady;
    assign SReady  = Advance;
    assign MValid  = Valid[2];
    assign MData   = Total;
    assign Busy    = |Valid;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN)
            Valid <= '0;
        else if (Advance)
            Valid <= {Valid[1:0], SValid && SReady};
    end

    always_ff @(posedge Clk) begin
        if (Advance && SValid) begin
            Pair0 <= {{3{PartialData[0][39]}}, PartialData[0]} + {{3{PartialData[1][39]}}, PartialData[1]};
            Pair1 <= {{3{PartialData[2][39]}}, PartialData[2]} + {{3{PartialData[3][39]}}, PartialData[3]};
            Pair2 <= {{3{PartialData[4][39]}}, PartialData[4]};
        end
        if (Advance && Valid[0]) begin
            Half0 <= Pair0 + Pair1;
            Half1 <= Pair2;
        end
        if (Advance && Valid[1]) begin
            Total <= Half0 + Half1;
        end
    end
endmodule

`default_nettype wire
