`default_nettype none

// Single-outstanding AXI slave transport for the DMA CSR aperture.
// 写数据先在本地锁存，下一拍提交；寄存器生效后才发送B响应。
module DmaCsrBus (
    input logic         ACLK,
    input logic         ARESETn,
    input logic         SAwValid,
    output logic        SAwReady,
    input logic  [31:0] SAwAddr,
    input logic  [2:0]  SAwSize,
    input logic  [1:0]  SAwBurst,
    input logic  [7:0]  SAwLen,
    input logic         SWValid,
    output logic        SWReady,
    input logic  [31:0] SWData,
    input logic         SWLast,
    output logic        SBValid,
    input logic         SBReady,
    output logic [1:0]  SBResp,
    input logic         SArValid,
    output logic        SArReady,
    /* verilator lint_off UNUSEDSIGNAL */
    input logic  [31:0] SArAddr,
    /* verilator lint_on UNUSEDSIGNAL */
    input logic  [2:0]  SArSize,
    input logic  [1:0]  SArBurst,
    input logic  [7:0]  SArLen,
    output logic        SRValid,
    input logic         SRReady,
    input logic  [31:0] ReadData,
    output logic [31:0] SRData,
    output logic [1:0]  SRResp,
    output logic        SRLast,
    input logic         WriteAllowed,
    output logic        WriteCommit,
    output logic [31:0] WriteAddr,
    output logic [31:0] WriteDataLocal
);
    localparam logic [1:0] RespOkay = 2'b00;
    localparam logic [1:0] RespSlverr = 2'b10;
    typedef enum logic [1:0] { CIdle, CAw, CApply, CB } WriteStateT;
    WriteStateT WriteState;
    logic        [31:0] AwAddrReg;
    logic               AwbadReg;
    logic        [31:0] WriteDataReg;
    logic               WriteGoodReg;
    logic               BValidReg;
    logic        [1:0]  BRespReg;
    logic               RValidReg;
    logic        [1:0]  RRespReg;
    logic        [31:0] RDataReg;

    assign SAwReady = (WriteState == CIdle);
    assign SWReady = (WriteState == CAw);
    assign SBValid = BValidReg;
    assign SBResp = BRespReg;
    assign SArReady = !RValidReg;
    assign SRValid = RValidReg;
    assign SRData = RDataReg;
    assign SRResp = RRespReg;
    assign SRLast = RValidReg;
    assign WriteCommit = (WriteState == CApply) && WriteGoodReg && WriteAllowed;
    assign WriteAddr = AwAddrReg;
    assign WriteDataLocal = WriteDataReg;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            WriteState <= CIdle;
            AwAddrReg <= 0;
            WriteDataReg <= 0;
            WriteGoodReg <= 0;
            AwbadReg <= 1'b0;
            BValidReg <= 1'b0;
            BRespReg <= RespOkay;
            RValidReg <= 1'b0;
            RRespReg <= RespOkay;
            RDataReg <= 0;
        end else begin
            if (BValidReg && SBReady) BValidReg <= 1'b0;
            if (RValidReg && SRReady) RValidReg <= 1'b0;
            if (SAwValid && SAwReady) begin
                AwAddrReg <= SAwAddr;
                AwbadReg <= (SAwSize != 3'd2) || (SAwLen != 0) ||
                    ((SAwBurst != 2'b00) && (SAwBurst != 2'b01)) ||
                    (SAwAddr[1:0] != 0) || (SAwAddr[31:16] != 16'h4003);
                WriteState <= CAw;
            end
            if (SWValid && SWReady) begin
                WriteDataReg <= SWData;
                WriteGoodReg <= !AwbadReg && SWLast;
                BRespReg <= AwbadReg || !SWLast ? RespSlverr : RespOkay;
                WriteState <= CApply;
            end
            if (WriteState == CApply) begin
                if (!WriteAllowed) BRespReg <= RespSlverr;
                BValidReg <= 1'b1;
                WriteState <= CB;
            end
            if (WriteState == CB && BValidReg && SBReady) WriteState <= CIdle;
            if (SArValid && SArReady) begin
                RValidReg <= 1'b1;
                RDataReg <= ReadData;
                RRespReg <= ((SArSize != 3'd2) || (SArLen != 0) ||
                    ((SArBurst != 2'b00) && (SArBurst != 2'b01)) ||
                    (SArAddr[1:0] != 0) || (SArAddr[31:16] != 16'h4003)) ? RespSlverr : RespOkay;
            end
        end
    end
endmodule

`default_nettype wire
