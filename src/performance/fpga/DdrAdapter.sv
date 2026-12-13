`default_nettype none
`timescale 1ns/1ps

/* verilator lint_off UNUSEDSIGNAL */

// Convert the project AXI subset (no ID/WSTRB) to a conventional 32-bit AXI
// slave interface.  This block is clocked entirely by ACLK; an FPGA wrapper
// places an axi_clock_converter after it.  It owns at most one write and one
// read transaction, matching the crossbar contract.
module DdrAdapter #(
    parameter logic [31:0] BaseAddr = 32'h6000_0000,
    parameter logic [31:0] WindowBytes = 32'h1000_0000,
    parameter bit FastAddressCheck = 1'b0
) (
    input logic         ACLK,
    input logic         ARESETn,
    input logic         Calibrated,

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
    output logic        SRLast,

    output logic [0:0]  MAwid,
    output logic [28:0] MAwAddr,
    output logic [7:0]  MAwLen,
    output logic [2:0]  MAwSize,
    output logic [1:0]  MAwBurst,
    output logic [0:0]  MAwlock,
    output logic [3:0]  MAwcache,
    output logic [2:0]  MAwprot,
    output logic [3:0]  MAwqos,
    output logic        MAwValid,
    input logic         MAwReady,
    output logic [31:0] MWData,
    output logic [3:0]  MWstrb,
    output logic        MWLast,
    output logic        MWValid,
    input logic         MWReady,
    input logic  [0:0]  MBid,
    input logic  [1:0]  MBResp,
    input logic         MBValid,
    output logic        MBReady,
    output logic [0:0]  MArid,
    output logic [28:0] MArAddr,
    output logic [7:0]  MArLen,
    output logic [2:0]  MArSize,
    output logic [1:0]  MArBurst,
    output logic [0:0]  MArlock,
    output logic [3:0]  MArcache,
    output logic [2:0]  MArprot,
    output logic [3:0]  MArqos,
    output logic        MArValid,
    input logic         MArReady,
    input logic  [0:0]  MRid,
    input logic  [31:0] MRData,
    input logic  [1:0]  MRResp,
    input logic         MRLast,
    input logic         MRValid,
    output logic        MRReady
);
    localparam logic [1:0] RespOkay = 2'b00;
    localparam logic [1:0] RespSlverr = 2'b10;
    localparam logic [1:0] RespDecerr = 2'b11;

    typedef enum logic [1:0] {WrIdle, WrAw, WrData, WrResp} WrStateT;
    typedef enum logic [1:0] {RdIdle, RdAr, RdData, RdBad} RdStateT;
    WrStateT WrState;
    RdStateT RdState;

    logic        [31:0] WrAddr, RdAddr;
    logic        [2:0]  WrSize, RdSize;
    logic        [1:0]  WrBurst, RdBurst;
    logic        [7:0]  WrLen, RdLen;
    logic        [8:0]  WrCount, RdCount;
    logic               WrLegal, WrBad;
    logic        [1:0]  WrError, RdError;
    logic               RdLegal;

    function automatic logic [32:0] LastByte(
        input logic  [31:0] Address, input logic [2:0] Size,
        input logic  [1:0]  Burst, input logic [7:0] Length);
        logic        [32:0] Bytes;
        logic        [12:0] PageBytes, PageEnd;
        begin
            Bytes = 33'd1 << Size;
            if (FastAddressCheck) begin
                PageBytes = (Burst == 2'b01) ? (({5'd0, Length} + 13'd1) << Size) : (13'd1 << Size);
                PageEnd = {1'b0, Address[11:0]} + PageBytes - 13'd1;
                LastByte = {PageEnd[12], Address[31:12], PageEnd[11:0]};
            end else if (Burst == 2'b01)
                LastByte = {1'b0,Address} + ({25'd0,Length}+1)*Bytes-1;
            else
                LastByte = {1'b0,Address} + Bytes - 1;
        end
    endfunction

    function automatic logic ValidShape(
        input logic  [31:0] Address, input logic [2:0] Size,
        input logic  [1:0]  Burst, input logic [7:0] Length);
        logic        [32:0] Last;
        begin
            Last = LastByte(Address, Size, Burst, Length);
            ValidShape = (Size <= 3'd2) &&
                ((Address & ((32'd1 << Size)-1)) == 0) &&
                ((Burst == 2'b00) || (Burst == 2'b01)) &&
                !Last[32] && (Last[31:0] < BaseAddr + WindowBytes) &&
                ((Address >= BaseAddr) && (Address < BaseAddr + WindowBytes)) &&
                ((Burst != 2'b01) || (Last[31:12] == Address[31:12]));
        end
    endfunction

    function automatic logic [1:0] RequestError(
        input logic  [31:0] Address, input logic [2:0] Size,
        input logic  [1:0]  Burst, input logic [7:0] Length);
        begin
            if ((Address >= BaseAddr) && (Address < BaseAddr + WindowBytes))
                RequestError = ValidShape(Address,Size,Burst,Length) ? RespOkay : RespSlverr;
            else
                RequestError = RespDecerr;
        end
    endfunction

    function automatic logic [28:0] OffsetAddr(input logic [31:0] Address);
        logic        [31:0] Delta;
        begin
            Delta = Address - BaseAddr;
            OffsetAddr = Delta[28:0];
        end
    endfunction

    function automatic logic [3:0] LaneStrb(input logic [31:0] Address,
                                              input logic  [2:0]  Size);
        begin
            LaneStrb = ((4'b0001 << (1 << Size))-1) << Address[1:0];
        end
    endfunction

    function automatic logic [31:0] RightAlign(input logic [31:0] Data,
                                                 input logic  [31:0] Address,
                                                 input logic  [2:0]  Size);
        logic        [5:0]  Shift;
        logic        [31:0] Mask;
        begin
            Shift = {4'd0,Address[1:0]} << 3;
            case (Size)
                3'd0: Mask = 32'h0000_00ff;
                3'd1: Mask = 32'h0000_ffff;
                default: Mask = 32'hffff_ffff;
            endcase
            RightAlign = (Data >> Shift) & Mask;
        end
    endfunction

    always_comb begin
        SAwReady = Calibrated && (WrState == WrIdle);
        SWReady = (WrState == WrData) && (!WrLegal || MWReady);
        SBValid = (WrState == WrResp) && (!WrLegal || WrBad || MBValid);
        SBResp = (!WrLegal) ? WrError : (WrBad ? RespSlverr : MBResp);
        SArReady = Calibrated && (RdState == RdIdle);
        SRValid = (RdState == RdBad) || ((RdState == RdData) && MRValid);
        SRData = (RdState == RdBad) ? 32'd0 : RightAlign(MRData,RdAddr,RdSize);
        SRResp = (RdState == RdBad) ? RdError : MRResp;
        SRLast = (RdState == RdBad) ? (RdCount == {1'b0,RdLen}) :
                  ((RdCount == {1'b0,RdLen}) || MRLast);

        MAwid = '0; MAwAddr = OffsetAddr(WrAddr); MAwLen = WrLen;
        MAwSize = WrSize; MAwBurst = WrBurst; MAwlock = '0;
        MAwcache = 4'b0011; MAwprot = 3'b000; MAwqos = '0;
        MAwValid = (WrState == WrAw) && WrLegal;
        // The project convention already places byte/halfword payload in the
        // address-selected WDATA lane.  Only WSTRB is synthesized here; do
        // not shift WDATA a second time.
        MWData = SWData;
        MWstrb = LaneStrb(WrAddr, WrSize);
        MWLast = SWLast || (WrCount == {1'b0,WrLen});
        MWValid = (WrState == WrData) && WrLegal && SWValid;
        MBReady = (WrState == WrResp) && !WrBad && SBReady;

        MArid = '0; MArAddr = OffsetAddr(RdAddr); MArLen = RdLen;
        MArSize = RdSize; MArBurst = RdBurst; MArlock = '0;
        MArcache = 4'b0011; MArprot = 3'b000; MArqos = '0;
        MArValid = (RdState == RdAr) && RdLegal;
        MRReady = (RdState == RdData) && SRReady;
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            WrState <= WrIdle; WrAddr <= '0; WrSize <= '0; WrBurst <= '0;
            WrLen <= '0; WrCount <= '0; WrLegal <= 1'b0; WrBad <= 1'b0;
            WrError <= RespOkay; RdState <= RdIdle; RdAddr <= '0;
            RdSize <= '0; RdBurst <= '0; RdLen <= '0; RdCount <= '0;
            RdLegal <= 1'b0; RdError <= RespOkay;
        end else begin
            if (WrState == WrIdle && SAwValid && SAwReady) begin
                WrAddr <= SAwAddr; WrSize <= SAwSize; WrBurst <= SAwBurst;
                WrLen <= SAwLen; WrCount <= '0;
                WrLegal <= ValidShape(SAwAddr,SAwSize,SAwBurst,SAwLen);
                WrError <= RequestError(SAwAddr,SAwSize,SAwBurst,SAwLen);
                WrBad <= 1'b0; WrState <= WrAw;
            end
            if (WrState == WrAw && WrLegal && MAwValid && MAwReady)
                WrState <= WrData;
            if (WrState == WrAw && !WrLegal)
                WrState <= WrData;
            if (WrState == WrData && SWValid && SWReady) begin
                if (SWLast != (WrCount == {1'b0,WrLen})) WrBad <= 1'b1;
                if (SWLast || (WrCount == {1'b0,WrLen}))
                    WrState <= WrResp;
                else begin
                    WrCount <= WrCount + 1'b1;
                    if (WrBurst == 2'b01) WrAddr <= WrAddr + (32'd1 << WrSize);
                end
            end
            if (WrState == WrResp && SBValid && SBReady)
                WrState <= WrIdle;

            if (RdState == RdIdle && SArValid && SArReady) begin
                RdAddr <= SArAddr; RdSize <= SArSize; RdBurst <= SArBurst;
                RdLen <= SArLen; RdCount <= '0;
                RdLegal <= ValidShape(SArAddr,SArSize,SArBurst,SArLen);
                RdError <= RequestError(SArAddr,SArSize,SArBurst,SArLen);
                RdState <= ValidShape(SArAddr,SArSize,SArBurst,SArLen) ? RdAr : RdBad;
            end
            if (RdState == RdAr && RdLegal && MArValid && MArReady)
                RdState <= RdData;
            if (RdState == RdData && MRValid && MRReady) begin
                if (RdCount == {1'b0,RdLen} || MRLast)
                    RdState <= RdIdle;
                else begin
                    RdCount <= RdCount + 1'b1;
                    if (RdBurst == 2'b01) RdAddr <= RdAddr + (32'd1 << RdSize);
                end
            end
            if (RdState == RdBad && SRValid && SRReady) begin
                if (RdCount == {1'b0,RdLen}) RdState <= RdIdle;
                else begin
                    RdCount <= RdCount + 1'b1;
                    if (RdBurst == 2'b01) RdAddr <= RdAddr + (32'd1 << RdSize);
                end
            end
        end
    end
endmodule

`default_nettype wire

/* verilator lint_on UNUSEDSIGNAL */
