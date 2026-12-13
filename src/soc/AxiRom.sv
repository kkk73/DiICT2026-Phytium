`default_nettype none

// Read-only AXI-subset program memory.  The byte-addressed image is loaded
// with $readmemh so the same Verilog HEX emitted by software/Makefile is used
// by simulation and can be translated to BRAM INIT data by a later FPGA flow.
module AxiRom #(
    parameter int unsigned MemBytes = 65536,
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
`ifndef DIICT_FPGA_XILINX
    logic        [7:0]                      Mem [0:MemBytes-1];
`else
    logic        [31:0]                     FpgaBramRData;
    logic        [$clog2(MemBytes / 4)-1:0] FpgaBramAddr;
    logic                                   FpgaRdEn;
`endif
    integer                                 InitI;
    typedef enum logic [1:0] {WIdle, WData, WResp} WstateT;
    typedef enum logic [1:0] {RIdle, RIssue, RData
`ifdef DIICT_FPGA_XILINX
                              , RBram
`endif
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

`ifndef DIICT_FPGA_XILINX
    initial begin
        for (InitI = 0; InitI < MemBytes; InitI = InitI + 1)
            Mem[InitI] = 8'h00;
        if (HexFile != "")
            $readmemh(HexFile, Mem);
    end
`else
    // The FPGA build uses a synchronous BRAM wrapper.  Simulation keeps the
    // original byte-addressed axi_rom model unless DIICT_FPGA_XILINX is set.
    ProgramRom #(.MemBytes(MemBytes), .HexFile(HexFile)) UBram (
        .ACLK(ACLK), .RdEn(FpgaRdEn), .RdAddr(FpgaBramAddr),
        .RdDataLocal(FpgaBramRData)
    );
    always_comb begin
        FpgaRdEn = (Rstate == RIssue) && RLegal;
        FpgaBramAddr = (RAddr - BaseAddr) >> 2;
    end
`endif

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            Wstate <= WIdle;
            WLen <= '0; WCount <= '0; WRespLocal <= Decerr; WBad <= 1'b0;
            Rstate <= RIdle; RAddr <= '0; RSize <= '0; RBurst <= '0;
            RLen <= '0; RCount <= '0; RDataQ <= '0; RRespQ <= Decerr;
            RLegal <= 1'b0;
        end else begin
            if (Wstate == WIdle && SAwValid && SAwReady) begin
                Wstate <= WData;
                WLen <= SAwLen; WCount <= '0; WBad <= 1'b0;
                WRespLocal <= ((SAwAddr - BaseAddr) < MemBytes) ? Slverr : Decerr;
            end
            if (Wstate == WData && SWValid && SWReady) begin
                if (SWLast != (WCount == {1'b0, WLen})) WBad <= 1'b1;
                if (SWLast || (WCount == {1'b0, WLen})) Wstate <= WResp;
                else begin
                    WCount <= WCount + 1'b1;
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
`ifdef DIICT_FPGA_XILINX
                    Rstate <= RBram;
`else
                    case (RSize)
                        3'd0: RDataQ <= {24'd0, Mem[RAddr-BaseAddr]};
                        3'd1: RDataQ <= {16'd0, Mem[RAddr-BaseAddr+1], Mem[RAddr-BaseAddr]};
                        default: RDataQ <= {Mem[RAddr-BaseAddr+3], Mem[RAddr-BaseAddr+2],
                                               Mem[RAddr-BaseAddr+1], Mem[RAddr-BaseAddr]};
                    endcase
                    Rstate <= RData;
`endif
                end else RDataQ <= 32'd0;
                if (!RLegal) Rstate <= RData;
            end
`ifdef DIICT_FPGA_XILINX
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
`endif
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
