`default_nettype none

// Parameterized AXI-subset SRAM slave (16 KiB in the current SoC).
//
// The interface is the project AXI subset: there is
// no ID or WSTRB, AW and W are independent, and one transaction is tracked in
// each direction.  The memory is byte addressed and little endian.  A
// sub-word read is right aligned in s_rdata; a sub-word write uses the low
// WDATA bits and the address selects the destination lane.
module AxiSram #(
    parameter int unsigned MemBytes = 65536,
    parameter logic [31:0] BaseAddr = 32'h2000_0000
) (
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
    input logic  [31:0] SArAddr,
    input logic  [2:0]  SArSize,
    input logic  [1:0]  SArBurst,
    input logic  [7:0]  SArLen,

    output logic        SRValid,
    input logic         SRReady,
    output logic [31:0] SRData,
    output logic [1:0]  SRResp,
    output logic        SRLast
);

    localparam logic [1:0] RespOkay   = 2'b00;
    localparam logic [1:0] RespSlverr = 2'b10;
    localparam logic [1:0] RespDecerr = 2'b11;

    localparam logic [31:0] LastAddr = BaseAddr + MemBytes - 1;

    typedef enum logic [1:0] {WrIdle, WrData, WrResp} WrStateT;
    // A synchronous BRAM read has an address/request cycle followed by a
    // registered data cycle.  Keeping ISSUE separate from DATA also makes the
    // response payload naturally stable while RREADY is low.
    typedef enum logic [1:0] {RdIdle, RdIssue, RdData} RdStateT;

    WrStateT WrState;
    RdStateT RdState;

    localparam int unsigned BankDepth = MemBytes / 4;

    // Generic simulation uses these byte lanes directly.  The FPGA build
    // replaces them with axi_sram_mem below, whose access pattern is
    // deliberately kept simple for RAMB inference.
`ifndef DIICT_FPGA_XILINX
    (* ram_style = "block" *) logic [7:0] MemLane0 [0:BankDepth-1];
    (* ram_style = "block" *) logic [7:0] MemLane1 [0:BankDepth-1];
    (* ram_style = "block" *) logic [7:0] MemLane2 [0:BankDepth-1];
    (* ram_style = "block" *) logic [7:0] MemLane3 [0:BankDepth-1];
`else
    logic        [7:0]  FpgaRdData0;
    logic        [7:0]  FpgaRdData1;
    logic        [7:0]  FpgaRdData2;
    logic        [7:0]  FpgaRdData3;
    logic               FpgaWrEn0;
    logic               FpgaWrEn1;
    logic               FpgaWrEn2;
    logic               FpgaWrEn3;
    logic        [31:0] FpgaWrData;
    logic        [31:0] FpgaWrAddr;
`endif


    logic        [31:0] WrAddr;
    logic        [2:0]  WrSize;
    logic        [1:0]  WrBurst;
    logic        [7:0]  WrLen;
    logic        [8:0]  WrCount;
    logic               WrLegal;
    logic        [1:0]  WrBaseResp;
    logic               WrBad;

    logic        [31:0] RdAddr;
    logic        [2:0]  RdSize;
    logic        [1:0]  RdBurst;
    logic        [7:0]  RdLen;
    logic        [8:0]  RdCount;
    logic               RdLegal;
    logic        [1:0]  RdBaseResp;
    logic        [1:0]  RdDataLane;
    logic        [2:0]  RdDataSize;
    logic        [7:0]  RdMem0;
    logic        [7:0]  RdMem1;
    logic        [7:0]  RdMem2;
    logic        [7:0]  RdMem3;

    logic        [32:0] AwLastByte;
    logic        [32:0] ArLastByte;
    logic               AwTarget;
    logic               ArTarget;
    logic               AwShape;
    logic               ArShape;
    logic               AwLegal;
    logic               ArLegal;
    logic        [1:0]  AwError;
    logic        [1:0]  ArError;

`ifdef DIICT_FPGA_XILINX
    wire                FpgaRdEn = (RdState == RdIssue) && RdLegal;
    wire         [31:0] FpgaRdAddr = WordIndex(RdAddr);
    wire                FpgaWrFire = (WrState == WrData) && SWValid && SWReady && WrLegal;

    always_comb begin
        FpgaWrEn0 = 1'b0;
        FpgaWrEn1 = 1'b0;
        FpgaWrEn2 = 1'b0;
        FpgaWrEn3 = 1'b0;
        FpgaWrData = SWData;
        FpgaWrAddr = WordIndex(WrAddr);
        if (FpgaWrFire) begin
            case (WrSize)
                3'd0: begin
                    case (WrAddr[1:0])
                        2'd0: FpgaWrEn0 = 1'b1;
                        2'd1: FpgaWrEn1 = 1'b1;
                        2'd2: FpgaWrEn2 = 1'b1;
                        default: FpgaWrEn3 = 1'b1;
                    endcase
                end
                3'd1: begin
                    if (WrAddr[1]) begin
                        FpgaWrEn2 = 1'b1;
                        FpgaWrEn3 = 1'b1;
                    end else begin
                        FpgaWrEn0 = 1'b1;
                        FpgaWrEn1 = 1'b1;
                    end
                end
                default: begin
                    FpgaWrEn0 = 1'b1;
                    FpgaWrEn1 = 1'b1;
                    FpgaWrEn2 = 1'b1;
                    FpgaWrEn3 = 1'b1;
                end
            endcase
        end
    end

    SramStorage #(.Depth(BankDepth)) UFpgaMem (
        .ACLK(ACLK), .RdEn(FpgaRdEn), .RdAddr(FpgaRdAddr[$clog2(BankDepth)-1:0]),
        .RdData0(FpgaRdData0), .RdData1(FpgaRdData1),
        .RdData2(FpgaRdData2), .RdData3(FpgaRdData3),
        .WrEn0(FpgaWrEn0), .WrEn1(FpgaWrEn1),
        .WrEn2(FpgaWrEn2), .WrEn3(FpgaWrEn3),
        .WrAddr(FpgaWrAddr[$clog2(BankDepth)-1:0]),
        .WrData0(FpgaWrData[7:0]), .WrData1(FpgaWrData[15:8]),
        .WrData2(FpgaWrData[23:16]), .WrData3(FpgaWrData[31:24])
    );
`endif

    integer             InitI;

    function automatic logic [32:0] BurstLastByte (
        input logic  [31:0] Address,
        input logic  [2:0]  Size,
        input logic  [1:0]  Burst,
        input logic  [7:0]  Length
    );
        logic        [32:0] BeatBytes;
        logic        [32:0] Beats;
        begin
            BeatBytes = 33'd1 << Size;
            Beats = {25'd0, Length} + 33'd1;
            if (Burst == 2'b01)
                BurstLastByte = {1'b0, Address} + Beats * BeatBytes - 33'd1;
            else
                BurstLastByte = {1'b0, Address} + BeatBytes - 33'd1;
        end
    endfunction

    function automatic logic InWindow (
        input logic  [32:0] FirstByte,
        input logic  [32:0] LastByte
    );
        begin
            InWindow = !FirstByte[32] && !LastByte[32] &&
                        (FirstByte[31:0] >= BaseAddr) &&
                        (LastByte[31:0] <= LastAddr);
        end
    endfunction

    function automatic logic NaturalAligned (
        input logic  [31:0] Address,
        input logic  [2:0]  Size
    );
        begin
            // The caller separately limits size to 0..2.  Keeping the
            // alignment test in this form also makes all address bits part
            // of the expression and avoids implicit lane truncation.
            NaturalAligned = ((Address & ((32'd1 << Size) - 32'd1)) == 32'd0);
        end
    endfunction

    function automatic logic [31:0] WordIndex (input logic [31:0] Address);
        begin
            WordIndex = (Address - BaseAddr) >> 2;
        end
    endfunction

    // The complete shape is checked at address-channel capture time.  An
    // outside-window request is DECERR; a request targeting this slave with
    // an unsupported shape is SLVERR.  FIXED bursts only need one beat to fit;
    // INCR bursts additionally have to remain on one 4 KiB page.
    always_comb begin
        AwLastByte = BurstLastByte(SAwAddr, SAwSize, SAwBurst, SAwLen);
        ArLastByte = BurstLastByte(SArAddr, SArSize, SArBurst, SArLen);
        AwTarget = (SAwAddr >= BaseAddr) && (SAwAddr <= LastAddr);
        ArTarget = (SArAddr >= BaseAddr) && (SArAddr <= LastAddr);
        AwShape = (SAwSize <= 3'd2) && NaturalAligned(SAwAddr, SAwSize) &&
                   ((SAwBurst == 2'b00) || (SAwBurst == 2'b01)) &&
                   InWindow({1'b0, SAwAddr}, AwLastByte) &&
                   ((SAwBurst != 2'b01) || (AwLastByte[31:12] == SAwAddr[31:12]));
        ArShape = (SArSize <= 3'd2) && NaturalAligned(SArAddr, SArSize) &&
                   ((SArBurst == 2'b00) || (SArBurst == 2'b01)) &&
                   InWindow({1'b0, SArAddr}, ArLastByte) &&
                   ((SArBurst != 2'b01) || (ArLastByte[31:12] == SArAddr[31:12]));
        AwLegal = AwTarget && AwShape;
        ArLegal = ArTarget && ArShape;
        AwError = AwLegal ? RespOkay : (AwTarget ? RespSlverr : RespDecerr);
        ArError = ArLegal ? RespOkay : (ArTarget ? RespSlverr : RespDecerr);
    end

    always_comb begin
        SAwReady = (WrState == WrIdle);
        SWReady  = (WrState == WrData);
        SBValid  = (WrState == WrResp);
        SBResp   = WrBad ? RespSlverr : WrBaseResp;

        SArReady = (RdState == RdIdle);
        SRValid  = (RdState == RdData);
        SRData   = 32'd0;
        SRResp   = RdLegal ? RespOkay : RdBaseResp;
        SRLast   = (RdCount == {1'b0, RdLen});
        if (RdState == RdData && RdLegal) begin
            case (RdDataSize)
                3'd0: begin
                    case (RdDataLane)
`ifdef DIICT_FPGA_XILINX
                        2'd0: SRData = {24'd0, FpgaRdData0};
                        2'd1: SRData = {24'd0, FpgaRdData1};
                        2'd2: SRData = {24'd0, FpgaRdData2};
                        default: SRData = {24'd0, FpgaRdData3};
`else
                        2'd0: SRData = {24'd0, RdMem0};
                        2'd1: SRData = {24'd0, RdMem1};
                        2'd2: SRData = {24'd0, RdMem2};
                        default: SRData = {24'd0, RdMem3};
`endif
                    endcase
                end
                3'd1: begin
                    if (RdDataLane[1])
`ifdef DIICT_FPGA_XILINX
                        SRData = {16'd0, FpgaRdData3, FpgaRdData2};
`else
                        SRData = {16'd0, RdMem3, RdMem2};
`endif
                    else
`ifdef DIICT_FPGA_XILINX
                        SRData = {16'd0, FpgaRdData1, FpgaRdData0};
`else
                        SRData = {16'd0, RdMem1, RdMem0};
`endif
                end
                default: begin
`ifdef DIICT_FPGA_XILINX
                    SRData = {FpgaRdData3, FpgaRdData2, FpgaRdData1, FpgaRdData0};
`else
                    SRData = {RdMem3, RdMem2, RdMem1, RdMem0};
`endif
                end
            endcase
        end
    end

    // Byte-lane write helper.  It is called only after the legal AW has been
    // accepted, so every indexed byte is inside the SRAM window.  Since this
    // AXI subset has no WSTRB, the address selects the active WDATA lane:
    // byte address +n uses WDATA[8*n +: 8], and a halfword at +2 uses
    // WDATA[31:16].  This is the M0 adapter's bus-level convention.
    task automatic WriteBeat (
        input logic  [31:0] Address,
        input logic  [2:0]  Size,
        input logic  [31:0] Data
    );
        begin
`ifndef DIICT_FPGA_XILINX
            case (Size)
                3'd0: begin
                    case (Address[1:0])
                        2'd0: MemLane0[(Address - BaseAddr) >> 2] <= Data[7:0];
                        2'd1: MemLane1[(Address - BaseAddr) >> 2] <= Data[15:8];
                        2'd2: MemLane2[(Address - BaseAddr) >> 2] <= Data[23:16];
                        default: MemLane3[(Address - BaseAddr) >> 2] <= Data[31:24];
                    endcase
                end
                3'd1: begin
                    if (Address[1]) begin
                        MemLane2[(Address - BaseAddr) >> 2] <= Data[23:16];
                        MemLane3[(Address - BaseAddr) >> 2] <= Data[31:24];
                    end else begin
                        MemLane0[(Address - BaseAddr) >> 2] <= Data[7:0];
                        MemLane1[(Address - BaseAddr) >> 2] <= Data[15:8];
                    end
                end
                default: begin
                    MemLane0[(Address - BaseAddr) >> 2] <= Data[7:0];
                    MemLane1[(Address - BaseAddr) >> 2] <= Data[15:8];
                    MemLane2[(Address - BaseAddr) >> 2] <= Data[23:16];
                    MemLane3[(Address - BaseAddr) >> 2] <= Data[31:24];
                end
            endcase
`endif
        end
    endtask

`ifndef DIICT_FPGA_XILINX
    initial begin
        // This is an FPGA bitstream initialization aid, not a reset clear.
        // Vivado may retain it as BRAM INIT data; ASIC/synthesis flows may
        // omit it and then software must initialize locations before reading.
        for (InitI = 0; InitI < BankDepth; InitI = InitI + 1) begin
            MemLane0[InitI] = 8'd0;
            MemLane1[InitI] = 8'd0;
            MemLane2[InitI] = 8'd0;
            MemLane3[InitI] = 8'd0;
        end
    end
`endif
    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            WrState     <= WrIdle;
            WrAddr      <= '0;
            WrSize      <= '0;
            WrBurst     <= '0;
            WrLen       <= '0;
            WrCount     <= '0;
            WrLegal     <= 1'b0;
            WrBaseResp <= RespOkay;
            WrBad       <= 1'b0;
            RdState     <= RdIdle;
            RdAddr      <= '0;
            RdSize      <= '0;
            RdBurst     <= '0;
            RdLen       <= '0;
            RdCount     <= '0;
            RdLegal     <= 1'b0;
            RdBaseResp <= RespOkay;
            RdDataLane <= '0;
            RdDataSize <= '0;
            RdMem0      <= '0;
            RdMem1      <= '0;
            RdMem2      <= '0;
            RdMem3      <= '0;
        end else begin
            if (WrState == WrIdle && SAwValid && SAwReady) begin
                WrState     <= WrData;
                WrAddr      <= SAwAddr;
                WrSize      <= SAwSize;
                WrBurst     <= SAwBurst;
                WrLen       <= SAwLen;
                WrCount     <= 9'd0;
                WrLegal     <= AwLegal;
                WrBaseResp <= AwError;
                WrBad       <= 1'b0;
            end

            if (WrState == WrData && SWValid && SWReady) begin
                // For a legal shape, commit each accepted beat to RAM.  An
                // early/late WLAST is a protocol error but is still consumed
                // so the B response and subsequent transactions can recover.
                if (WrLegal)
                    WriteBeat(WrAddr, WrSize, SWData);
                if (SWLast != (WrCount == {1'b0, WrLen}))
                    WrBad <= 1'b1;

                if (SWLast || (WrCount == {1'b0, WrLen})) begin
                    WrState <= WrResp;
                end else begin
                    WrCount <= WrCount + 9'd1;
                    if (WrBurst == 2'b01)
                        WrAddr <= WrAddr + (32'd1 << WrSize);
                end
            end

            if (WrState == WrResp && SBValid && SBReady)
                WrState <= WrIdle;

            if (RdState == RdIdle && SArValid && SArReady) begin
                RdState     <= RdIssue;
                RdAddr      <= SArAddr;
                RdSize      <= SArSize;
                RdBurst     <= SArBurst;
                RdLen       <= SArLen;
                RdCount     <= 9'd0;
                RdLegal     <= ArLegal;
                RdBaseResp <= ArError;
            end

            if (RdState == RdIssue) begin
                RdDataLane <= RdAddr[1:0];
                RdDataSize <= RdSize;
                // Legal reads use synchronous BRAM outputs.  Illegal reads
                // still produce the requested number of zero/error beats but
                // never index or read the RAM banks.
                if (RdLegal) begin
`ifndef DIICT_FPGA_XILINX
                    RdMem0 <= MemLane0[WordIndex(RdAddr)];
                    RdMem1 <= MemLane1[WordIndex(RdAddr)];
                    RdMem2 <= MemLane2[WordIndex(RdAddr)];
                    RdMem3 <= MemLane3[WordIndex(RdAddr)];
`else
                    RdMem0 <= 8'd0;
                    RdMem1 <= 8'd0;
                    RdMem2 <= 8'd0;
                    RdMem3 <= 8'd0;
`endif
                end else begin
                    RdMem0 <= 8'd0;
                    RdMem1 <= 8'd0;
                    RdMem2 <= 8'd0;
                    RdMem3 <= 8'd0;
                end
                RdState <= RdData;
            end

            if (RdState == RdData && SRValid && SRReady) begin
                if (RdCount == {1'b0, RdLen}) begin
                    RdState <= RdIdle;
                end else begin
                    RdCount <= RdCount + 9'd1;
                    if (RdBurst == 2'b01)
                        RdAddr <= RdAddr + (32'd1 << RdSize);
                    RdState <= RdIssue;
                end
            end
        end
    end

endmodule

`default_nettype wire
