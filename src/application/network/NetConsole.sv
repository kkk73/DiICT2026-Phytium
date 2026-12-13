`default_nettype none

// M0的网口输出寄存器。16字节组成一条日志，换行、满包或Flush提交。
// 待发送时保持整包，CPU通过Ready轮询，不覆盖尚未接收的文字。
module NetConsole (
    input  logic         Clk,
    input  logic         ResetN,
    input  logic         WriteValid,
    input  logic [15:0]  WriteAddr,
    input  logic [31:0]  WriteData,
    output logic        WriteError,
    input  logic [15:0]  ReadAddr,
    output logic [31:0]  ReadData,
    output logic        ReadError,
    output logic        MValid,
    input  logic        MReady,
    output logic [175:0] MData
);
    logic [127:0] Text;
    logic [4:0] Count;
    logic [31:0] Sequence;
    assign MData = {Sequence, 8'd0, 3'd0, Count, Text};
    always_comb begin
        WriteError = 1'b1;
        case (WriteAddr)
            16'h0104: WriteError = MValid || WriteData[31:8] != 0;
            16'h0108: WriteError = MValid || WriteData != 1;
            default: begin end
        endcase
        ReadError = !(ReadAddr inside {16'h0100,16'h0104,16'h0108,16'h010c});
        ReadData = 0;
        case (ReadAddr)
            16'h0100: ReadData = {19'd0, Count, 6'd0, MValid, !MValid};
            16'h010c: ReadData = Sequence;
            default: begin end
        endcase
    end
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Text <= 0;
            Count <= 0;
            Sequence <= 0;
            MValid <= 0;
        end else begin
            if (MValid && MReady) begin
                MValid <= 0;
                Sequence <= Sequence + 1;
                Count <= 0;
                Text <= 0;
            end
            if (WriteValid && !WriteError) begin
                if (WriteAddr == 16'h0104) begin
                    Text[127-int'(Count)*8 -: 8] <= WriteData[7:0];
                    Count <= Count + 1;
                    if (Count == 15 || WriteData[7:0] == 10) MValid <= 1;
                end else if (WriteAddr == 16'h0108 && Count != 0) MValid <= 1;
            end
        end
    end
endmodule
`default_nettype wire
