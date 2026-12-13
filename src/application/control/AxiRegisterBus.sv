`default_nettype none

// 32-bit 单拍寄存器访问；不支持的 burst 仍收完并返回错误，不留下未完成事务。
module AxiRegisterBus (
    input  logic               Clk,
    input  logic               ResetN,
    input  logic               SAwValid,
    output logic               SAwReady,
    input  logic        [31:0] SAwAddr,
    input  logic        [2:0]  SAwSize,
    input  logic        [1:0]  SAwBurst,
    input  logic        [7:0]  SAwLen,
    input  logic               SWValid,
    output logic               SWReady,
    input  logic        [31:0] SWData,
    input  logic               SWLast,
    output logic               SBValid,
    input  logic               SBReady,
    output logic        [1:0]  SBResp,
    input  logic               SArValid,
    output logic               SArReady,
    input  logic        [31:0] SArAddr,
    input  logic        [2:0]  SArSize,
    input  logic        [1:0]  SArBurst,
    input  logic        [7:0]  SArLen,
    output logic               SRValid,
    input  logic               SRReady,
    output logic        [31:0] SRData,
    output logic        [1:0]  SRResp,
    output logic               SRLast,
    output logic               WriteValid,
    output logic        [15:0] WriteAddr,
    output logic        [31:0] WriteData,
    input  logic               WriteError,
    output logic        [15:0] ReadAddr,
    input  logic        [31:0] ReadData,
    input  logic               ReadError
);
    logic WriteActive, WriteBad, ReadActive, ReadBad;
    logic [8:0] WriteLeft, ReadLeft;
    logic [31:0] ReadHold;
    logic [1:0] ReadResp;

    function automatic logic BadAccess(input logic [17:0] Addr, input logic [2:0] Size,
                                       input  logic        [1:0]  Burst, input logic [7:0] Len);
        return Addr[17:2] != 16'h4002 || Addr[1:0] != 0 ||
               Size != 2 || Burst > 1 || Len != 0;
    endfunction

    assign SAwReady = !WriteActive && !SBValid;
    assign SWReady = WriteActive;
    assign WriteValid = SWValid && SWReady && !WriteBad && SWLast && WriteLeft == 1;
    assign WriteData = SWData;
    assign SArReady = !ReadActive;
    assign ReadAddr = SArAddr[15:0];
    assign SRValid = ReadActive;
    assign SRData = ReadHold;
    assign SRResp = ReadResp;
    assign SRLast = ReadLeft == 1;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            WriteActive <= 1'b0;
            WriteBad <= 1'b0;
            WriteLeft <= 0;
            WriteAddr <= 0;
            SBValid <= 1'b0;
            SBResp <= 0;
            ReadActive <= 1'b0;
            ReadBad <= 1'b0;
            ReadLeft <= 0;
            ReadHold <= 0;
            ReadResp <= 0;
        end else begin
            if (SBValid && SBReady)
                SBValid <= 1'b0;
            if (SAwValid && SAwReady) begin
                WriteActive <= 1'b1;
                WriteAddr <= SAwAddr[15:0];
                WriteBad <= BadAccess({SAwAddr[31:16], SAwAddr[1:0]}, SAwSize, SAwBurst, SAwLen);
                WriteLeft <= {1'b0, SAwLen} + 9'd1;
            end
            if (SWValid && SWReady) begin
                if (SWLast || WriteLeft == 1) begin
                    WriteActive <= 1'b0;
                    SBValid <= 1'b1;
                    SBResp <= WriteBad || !SWLast || WriteLeft != 1 || WriteError ? 2'b10 : 2'b00;
                end else WriteLeft <= WriteLeft - 1'b1;
            end
            if (SArValid && SArReady) begin
                ReadActive <= 1'b1;
                ReadBad <= BadAccess({SArAddr[31:16], SArAddr[1:0]}, SArSize, SArBurst, SArLen);
                ReadLeft <= {1'b0, SArLen} + 9'd1;
                ReadHold <= BadAccess({SArAddr[31:16], SArAddr[1:0]}, SArSize, SArBurst, SArLen) ? 0 : ReadData;
                ReadResp <= BadAccess({SArAddr[31:16], SArAddr[1:0]}, SArSize, SArBurst, SArLen) || ReadError ? 2'b10 : 2'b00;
            end else if (SRValid && SRReady) begin
                if (ReadLeft == 1)
                    ReadActive <= 1'b0;
                else begin
                    ReadLeft <= ReadLeft - 1'b1;
                    if (ReadBad)
                        ReadHold <= 0;
                end
            end
        end
    end

endmodule

`default_nettype wire
