`default_nettype none

// Q1.15 coefficients: remove fifteen fractional bits once, after all partial
// sums have joined. Round half away from zero and saturate to signed 16 bits.
module FirQuantize (
    input  logic                           Clk,
    input  logic                           ResetN,
    input  logic                           SValid,
    output logic                           SReady,
    input  logic signed [42:0]             RawData,
    output logic                           MValid,
    input  logic                           MReady,
    output logic signed [15:0]             MData,
    output logic signed [42:0]             MRaw,
    output logic                           MSaturated
);
    logic signed        [43:0] Extended;
    logic               [43:0] Magnitude;
    logic               [43:0] Rounded;
    logic signed        [43:0] SignedRounded;
    logic signed        [15:0] Quantized;
    logic                      Saturated;

    assign SReady = !MValid || MReady;
    always_comb begin
        Extended = {RawData[42], RawData};
        Magnitude = Extended < 0 ? $unsigned(-Extended) : $unsigned(Extended);
        Rounded = (Magnitude + 44'd16384) >> 15;
        SignedRounded = Extended < 0 ? -$signed(Rounded) : $signed(Rounded);
        Saturated = SignedRounded < -44'sd32768 || SignedRounded > 44'sd32767;
        if (Saturated)
            Quantized = Extended < 0 ? 16'sh8000 : 16'sh7fff;
        else
            Quantized = SignedRounded[15:0];
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            MValid <= 1'b0;
            MData <= 16'sd0;
            MRaw <= 43'sd0;
            MSaturated <= 1'b0;
        end else if (SReady) begin
            MValid <= SValid;
            if (SValid) begin
                MData <= Quantized;
                MRaw <= RawData;
                MSaturated <= Saturated;
            end
        end
    end
endmodule

`default_nettype wire
