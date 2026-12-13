`default_nettype none

// 一个子滤波器：先配对样本，再乘法和逐级加法。不同长度统一经过七拍。
module FirDotPipe #(
    parameter int Taps     = 27,
    // 只改变综合映射，前仿的算术和拍数相同。
    /* verilator lint_off UNUSEDPARAM */
    parameter bit DspFirst = 1'b0,
    /* verilator lint_on UNUSEDPARAM */
    parameter int Symmetry = 0  // 0完整，1对称，2反对称
) (
    input  logic                    Clk,
    input  logic                    Enable,
    input  logic signed [18:0]      Samples [0:Taps-1],
    input  logic                    CoeffLoad,
    input  logic [4:0]              CoeffIndex,
    input  logic signed [17:0]      Coefficient,
    output logic signed [39:0]      Result
);
    localparam int Terms = Symmetry == 0 ? Taps :
                          Symmetry == 1 ? (Taps+1)/2 : Taps/2;
    logic signed [18:0] SampleRegister [0:Terms-1];
    logic signed [17:0] CoeffRegister [0:Terms-1];
    (* use_dsp = "yes" *) logic signed [36:0] Product [0:Terms-1];

    for (genvar Index = 0; Index < Terms; Index++) begin : GProduct
        always_ff @(posedge Clk) if (CoeffLoad && CoeffIndex == 5'(Index))
            CoeffRegister[Index] <= Coefficient;
        always_ff @(posedge Clk) if (Enable) begin
            if (Symmetry == 0 || Index == Taps-1-Index)
                SampleRegister[Index] <= Samples[Index];
            else if (Symmetry == 1)
                SampleRegister[Index] <= Samples[Index] + Samples[Taps-1-Index];
            else
                SampleRegister[Index] <= Samples[Index] - Samples[Taps-1-Index];
            Product[Index]       <= SampleRegister[Index] * CoeffRegister[Index];
        end
    end

    // 每一级只保留乘积和求和所需的位数；加法不另外占DSP。
    for (genvar Level = 1; Level <= 5; Level++) begin : GSum
        localparam int Width = Level > 3 ? 40 : 37+Level;
        localparam int Count = (Terms + (1 << Level) - 1) >> Level;
        localparam int Previous = (Terms + (1 << (Level-1)) - 1) >> (Level-1);
        (* use_dsp = (DspFirst && Level == 1) ? "yes" : "no" *) logic signed [Width-1:0] Value [0:Count-1];
        for (genvar Index = 0; Index < Count; Index++) begin : GNode
            if (Level == 1) begin : GFirst
                always_ff @(posedge Clk) if (Enable) begin
                    if (2*Index+1 < Previous)
                        Value[Index] <= 38'(Product[2*Index]) + 38'(Product[2*Index+1]);
                    else
                        Value[Index] <= 38'(Product[2*Index]);
                end
            end else begin : GNext
                always_ff @(posedge Clk) if (Enable) begin
                    if (2*Index+1 < Previous)
                        Value[Index] <= Width'(GSum[Level-1].Value[2*Index]) +
                                        Width'(GSum[Level-1].Value[2*Index+1]);
                    else
                        Value[Index] <= Width'(GSum[Level-1].Value[2*Index]);
                end
            end
        end
    end
    assign Result = 40'(GSum[5].Value[0]);
endmodule
`default_nettype wire
