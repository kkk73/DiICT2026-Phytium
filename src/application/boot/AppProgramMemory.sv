`default_nettype none

// App启动区0x0000～0x0fff只读；0x1000以后的应用区可装入SD代码。
// 读写地址独立接收，背压期间响应保持，非法burst完整报错收尾。
module AppProgramMemory #(
    parameter int unsigned MemBytes = 16384,
    parameter logic [31:0] BaseAddr = 32'h0000_0000,
    parameter string HexFile = ""
) (
    input logic                             ACLK,
    input logic                             ARESETn,
    input logic                             SAwValid,
    output logic                            SAwReady,
    input logic  [31:0]                     SAwAddr,
    /* verilator lint_off UNUSEDSIGNAL */
    input logic  [2:0]                      SAwSize,
    input logic  [1:0]                      SAwBurst,
    /* verilator lint_on UNUSEDSIGNAL */
    input logic  [7:0]                      SAwLen,
    input logic                             SWValid,
    output logic                            SWReady,
    /* verilator lint_off UNUSEDSIGNAL */
    input logic  [31:0]                     SWData,
    /* verilator lint_on UNUSEDSIGNAL */
    input logic                             SWLast,
    output logic                            SBValid,
    input logic                             SBReady,
    output logic [1:0]                      SBResp,
    input logic                             SArValid,
    output logic                            SArReady,
    input logic  [31:0]                     SArAddr,
    input logic  [2:0]                      SArSize,
    input logic  [1:0]                      SArBurst,
    input logic  [7:0]                      SArLen,
    output logic                            SRValid,
    input logic                             SRReady,
    output logic [31:0]                     SRData,
    output logic [1:0]                      SRResp,
    output logic                            SRLast
);
    localparam logic [1:0] Okay = 2'b00;
    localparam logic [1:0] Slverr = 2'b10;
    localparam logic [1:0] Decerr = 2'b11;
    logic        [31:0]                     FpgaBramRData;
    logic        [$clog2(MemBytes / 4)-1:0] FpgaBramAddr;
    logic                                   FpgaRdEn;
    logic [31:0] WAddr;
    logic [2:0] WSize;
    logic [1:0] WBurst;
    logic WLegal;
    logic [32:0] AwLast;
    logic AwLegal;
    logic [3:0] WriteMask;
    typedef enum logic [1:0] {WIdle, WData, WResp} WstateT;
    typedef enum logic [1:0] {RIdle, RIssue, RData
                              , RBram
                              } RstateT;
    WstateT Wstate;
    RstateT Rstate;
    logic        [7:0]                      WLen;
    logic        [8:0]                      WCount;
    logic        [1:0]                      WRespLocal;
    logic                                   WBad;
    logic        [31:0]                     RAddr;
    logic        [2:0]                      RSize;
    logic        [1:0]                      RBurst;
    logic        [7:0]                      RLen;
    logic        [8:0]                      RCount;
    logic        [31:0]                     RDataQ;
    logic        [1:0]                      RRespQ;
    logic                                   RLegal;

    function automatic logic [32:0] LastByte(input logic [31:0] Addr,
                                                input logic  [2:0]                      Size,
                                                input logic  [1:0]                      Burst,
                                                input logic  [7:0]                      Len);
        logic        [32:0]                     Bytes;
        begin
            Bytes = 33'd1 << Size;
            if (Burst == 2'b01)
                LastByte = {1'b0, Addr} + ({25'd0, Len} + 33'd1) * Bytes - 33'd1;
            else
                LastByte = {1'b0, Addr} + Bytes - 33'd1;
        end
    endfunction

    logic        [32:0]                     ArLast;
    logic                                   ArTarget;
    logic                                   ArLegal;
    always_comb begin
        AwLast = LastByte(SAwAddr, SAwSize, SAwBurst, SAwLen);
        AwLegal = (SAwAddr - BaseAddr) >= 4096 && (SAwAddr - BaseAddr) < MemBytes &&
                  !AwLast[32] && (AwLast[31:0] - BaseAddr) < MemBytes && SAwSize <= 2 &&
                  (SAwAddr & ((32'd1 << SAwSize)-1)) == 0 && SAwBurst <= 1 &&
                  (SAwBurst != 1 || AwLast[31:12] == SAwAddr[31:12]);
        WriteMask = 0;
        if (Wstate == WData && SWValid && WLegal && !WBad &&
            SWLast == (WCount == {1'b0, WLen}))
            case (WSize)
                0: WriteMask = 4'b0001 << WAddr[1:0];
                1: WriteMask = 4'b0011 << WAddr[1:0];
                default: WriteMask = 4'b1111;
            endcase
        ArLast = LastByte(SArAddr, SArSize, SArBurst, SArLen);
        ArTarget = ((SArAddr - BaseAddr) < MemBytes);
        ArLegal = ArTarget && !ArLast[32] &&
                   ((ArLast[31:0] - BaseAddr) < MemBytes) &&
                   (SArSize <= 3'd2) &&
                   ((SArAddr & ((32'd1 << SArSize) - 1)) == 0) &&
                   ((SArBurst == 2'b00) || (SArBurst == 2'b01)) &&
                   ((SArBurst != 2'b01) || (ArLast[31:12] == SArAddr[31:12]));
        SAwReady = (Wstate == WIdle);
        SWReady  = (Wstate == WData);
        SBValid  = (Wstate == WResp);
        SBResp   = WBad ? Slverr : WRespLocal;
        SArReady = (Rstate == RIdle);
        SRValid  = (Rstate == RData);
        SRData   = RDataQ;
        SRResp   = RLegal ? Okay : RRespQ;
        SRLast   = (RCount == {1'b0, RLen});
    end

    // FPGA与前仿均采用一拍同步读存储，应用装载不会覆盖启动区。
    ProgramStore #(.MemBytes(MemBytes), .HexFile(HexFile)) UBram (
        .ACLK(ACLK), .RdEn(FpgaRdEn), .RdAddr(FpgaBramAddr),
        .RdDataLocal(FpgaBramRData),
        .WrMask(WriteMask), .WrAddr($clog2(MemBytes/4)'((WAddr-BaseAddr)>>2)),
        .WrData(SWData << (WAddr[1:0]*8))
    );
    always_comb begin
        FpgaRdEn = (Rstate == RIssue) && RLegal;
        FpgaBramAddr = $clog2(MemBytes/4)'((RAddr - BaseAddr) >> 2);
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            Wstate <= WIdle;
            WAddr <= 0; WSize <= 0; WBurst <= 0; WLegal <= 0;
            WLen <= '0; WCount <= '0; WRespLocal <= Decerr; WBad <= 1'b0;
            Rstate <= RIdle; RAddr <= '0; RSize <= '0; RBurst <= '0;
            RLen <= '0; RCount <= '0; RDataQ <= '0; RRespQ <= Decerr;
            RLegal <= 1'b0;
        end else begin
            if (Wstate == WIdle && SAwValid && SAwReady) begin
                Wstate <= WData;
                WAddr <= SAwAddr; WSize <= SAwSize; WBurst <= SAwBurst; WLegal <= AwLegal;
                WLen <= SAwLen; WCount <= '0; WBad <= 1'b0;
                WRespLocal <= AwLegal ? Okay : (((SAwAddr - BaseAddr) < MemBytes) ? Slverr : Decerr);
            end
            if (Wstate == WData && SWValid && SWReady) begin
                if (SWLast != (WCount == {1'b0, WLen})) WBad <= 1'b1;
                if (SWLast || (WCount == {1'b0, WLen})) Wstate <= WResp;
                else begin
                    WCount <= WCount + 1'b1;
                    if (WBurst == 1) WAddr <= WAddr + (32'd1 << WSize);
                end
            end
            if (Wstate == WResp && SBValid && SBReady) Wstate <= WIdle;

            if (Rstate == RIdle && SArValid && SArReady) begin
                Rstate <= RIssue; RAddr <= SArAddr; RSize <= SArSize;
                RBurst <= SArBurst; RLen <= SArLen; RCount <= '0;
                RLegal <= ArLegal;
                RRespQ <= ArLegal ? Okay : (ArTarget ? Slverr : Decerr);
            end
            if (Rstate == RIssue) begin
                if (RLegal) begin
                    Rstate <= RBram;
                end else RDataQ <= 32'd0;
                if (!RLegal) Rstate <= RData;
            end
            if (Rstate == RBram) begin
                case (RSize)
                    3'd0: begin
                        case (RAddr[1:0])
                            2'd0: RDataQ <= {24'd0, FpgaBramRData[7:0]};
                            2'd1: RDataQ <= {24'd0, FpgaBramRData[15:8]};
                            2'd2: RDataQ <= {24'd0, FpgaBramRData[23:16]};
                            default: RDataQ <= {24'd0, FpgaBramRData[31:24]};
                        endcase
                    end
                    3'd1: begin
                        if (RAddr[1])
                            RDataQ <= {16'd0, FpgaBramRData[31:16]};
                        else
                            RDataQ <= {16'd0, FpgaBramRData[15:0]};
                    end
                    default: RDataQ <= FpgaBramRData;
                endcase
                Rstate <= RData;
            end
            if (Rstate == RData && SRValid && SRReady) begin
                if (RCount == {1'b0, RLen}) Rstate <= RIdle;
                else begin
                    RCount <= RCount + 1'b1;
                    if (RBurst == 2'b01) RAddr <= RAddr + (32'd1 << RSize);
                    Rstate <= RIssue;
                end
            end
        end
    end
endmodule

`default_nettype wire
