`default_nettype none

// 两个逻辑配置bank保存在LUTRAM。提交时分批读取原系数，供DSP系数寄存器装入。
module FirCoefficientStore #(
    parameter int Lanes = 3
) (
    input  logic                      Clk,
    input  logic                      ResetN,
    input  logic                      Write,
    input  logic                      WriteBank,
    input  logic [5:0]               WriteIndex,
    input  logic signed [15:0]       WriteData,
    input  logic                      Read,
    input  logic                      ReadBank,
    input  logic [5:0]               ReadIndex,
    output logic                      ReadValid,
    output logic [5:0]               ResultIndex,
    output logic signed [15:0]       Result [0:Lanes-1]
);
    (* ram_style = "distributed" *) logic signed [15:0] Storage [0:127];
    logic [127:0] Written;
    logic [6:0] WriteAddress;
    assign WriteAddress = {WriteBank,WriteIndex};
    always_ff @(posedge Clk) if (Write) Storage[WriteAddress] <= WriteData;
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Written <= 0;
            ReadValid <= 0;
            ResultIndex <= 0;
        end else begin
            if (Write) Written[WriteAddress] <= 1;
            ReadValid <= Read;
            if (Read) ResultIndex <= ReadIndex;
        end
    end
    for (genvar Lane = 0; Lane < Lanes; Lane++) begin : GRead
        logic [6:0] Address;
        assign Address = {ReadBank,ReadIndex};
        always_ff @(posedge Clk) if (Read)
            Result[Lane] <= Lane == 0 && ReadIndex <= 40 && Written[Address] ? Storage[Address] : 16'sd0;
    end
endmodule
`default_nettype wire
