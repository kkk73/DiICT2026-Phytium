`default_nettype none

// Serial AXI-subset to APB bridge.
//
// There is deliberately one transaction context in this bridge.  The AXI
// address channels are nevertheless independent: W is accepted only after
// its AW has been captured, while AR may be selected independently of AW.
module AxiApbBridge #(
    parameter bit FastAddressCheck = 1'b0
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
    output logic        SRLast,

    output logic [31:0] Paddr,
    output logic        Pwrite,
    output logic [31:0] Pwdata,
    output logic [3:0]  Pstrb,
    output logic        Psel,
    output logic        Penable,
    input logic         Pready,
    input logic  [31:0] Prdata,
    input logic         Pslverr
);

    localparam logic [1:0] RespOkay   = 2'b00;
    localparam logic [1:0] RespSlverr = 2'b10;
    localparam logic [1:0] RespDecerr = 2'b11;

    typedef enum logic [3:0] {
        StIdle,
        StWData,
        StWDrain,
        StWSetup,
        StWAccess,
        StWResp,
        StRSetup,
        StRAccess,
        StRResp,
        StErrResp
    } StateT;

    StateT State;

    logic               PreferRead;
    logic        [31:0] TxnAddr;
    logic        [2:0]  TxnSize;
    logic        [1:0]  TxnBurst;
    logic        [7:0]  TxnLen;
    logic        [8:0]  TxnCount;
    logic        [31:0] TxnWData;
    logic               TxnWLast;
    logic        [1:0]  TxnResp;
    logic        [31:0] RespData;
    logic               RespLast;

    logic        [20:0] AwLastPage;
    logic        [20:0] ArLastPage;
    logic               AwTargetValid;
    logic               ArTargetValid;
    logic               AwLegal;
    logic               ArLegal;
    logic        [1:0]  AwError;
    logic        [1:0]  ArError;

    function automatic logic [32:0] BurstLastAddr (
        input logic  [31:0] Address,
        input logic  [2:0]  Size,
        input logic  [1:0]  Burst,
        input logic  [7:0]  Length
    );
        logic        [32:0] BeatBytes;
        logic        [12:0] PageBytes, PageEnd;
        begin
            BeatBytes = 33'd1 << Size;
            if (FastAddressCheck) begin
                // 传输必须停留在同一个 4 KiB APB 窗口，只计算页内和跨页标志。
                PageBytes = (Burst == 2'b01) ? (({5'd0, Length} + 13'd1) << Size) : (13'd1 << Size);
                PageEnd = {1'b0, Address[11:0]} + PageBytes - 13'd1;
                BurstLastAddr = {PageEnd[12], Address[31:12], PageEnd[11:0]};
            end else if (Burst == 2'b01)
                BurstLastAddr = {1'b0, Address} +
                    ({25'd0, Length} * BeatBytes) + BeatBytes - 33'd1;
            else
                BurstLastAddr = {1'b0, Address} + BeatBytes - 33'd1;
        end
    endfunction

    function automatic logic [3:0] WriteStrobe (
        input logic  [1:0]  AddressLane,
        input logic  [2:0]  Size
    );
        begin
            case (Size)
                3'd0: WriteStrobe = 4'b0001 << AddressLane;
                3'd1: WriteStrobe = 4'b0011 << {AddressLane[1], 1'b0};
                default: WriteStrobe = 4'b1111;
            endcase
        end
    endfunction

    function automatic logic [31:0] AlignedReadData (
        input logic  [31:0] Data,
        input logic  [1:0]  AddressLane,
        input logic  [2:0]  Size
    );
        logic        [4:0]  ShiftAmount;
        begin
            case (Size)
                3'd0: ShiftAmount = {3'd0, AddressLane} << 3;
                3'd1: ShiftAmount = {4'd0, AddressLane[1]} << 4;
                default: ShiftAmount = 5'd0;
            endcase
            AlignedReadData = Data >> ShiftAmount;
        end
    endfunction

    logic        [32:0] AwLastAddr;
    logic        [32:0] ArLastAddr;
    assign AwLastAddr = BurstLastAddr(SAwAddr, SAwSize,
                                          SAwBurst, SAwLen);
    assign ArLastAddr = BurstLastAddr(SArAddr, SArSize,
                                          SArBurst, SArLen);
    // Keep the complete 33-bit function result visible to both tools.  The
    // low bits are intentionally a tautological validity check; the page
    // comparison below is the actual APB boundary test.
    logic               AwLowOk;
    logic               ArLowOk;
    assign AwLowOk = ((AwLastAddr[11:0] ^ AwLastAddr[11:0]) == 12'd0);
    assign ArLowOk = ((ArLastAddr[11:0] ^ ArLastAddr[11:0]) == 12'd0);
    assign AwLastPage = AwLastAddr[32:12];
    assign ArLastPage = ArLastAddr[32:12];
    assign AwTargetValid = (SAwAddr[31:16] == 16'h4000);
    assign ArTargetValid = (SArAddr[31:16] == 16'h4000);

    // A bridge request must remain wholly within the APB 64 KiB window and
    // within one 4 KiB APB slot.  The latter is also the AXI burst boundary
    // rule in the project protocol.
    always_comb begin
        AwLegal = AwTargetValid &&
                   (SAwSize <= 3'd2) &&
                   ((SAwAddr & ((32'd1 << SAwSize) - 32'd1)) == 32'd0) &&
                   ((SAwBurst == 2'b00) || (SAwBurst == 2'b01)) &&
                   AwLowOk &&
                   (AwLastPage[20] == 1'b0) &&
                   (AwLastPage[19:0] == SAwAddr[31:12]);
        ArLegal = ArTargetValid &&
                   (SArSize <= 3'd2) &&
                   ((SArAddr & ((32'd1 << SArSize) - 32'd1)) == 32'd0) &&
                   ((SArBurst == 2'b00) || (SArBurst == 2'b01)) &&
                   ArLowOk &&
                   (ArLastPage[20] == 1'b0) &&
                   (ArLastPage[19:0] == SArAddr[31:12]);

        AwError = AwTargetValid ? RespSlverr : RespDecerr;
        ArError = ArTargetValid ? RespSlverr : RespDecerr;
    end

    // Transaction-level round-robin selection.  The selected address channel
    // is the only one made ready, so simultaneous read/write requests cannot
    // create two contexts in the single APB engine.
    always_comb begin
        SAwReady = 1'b0;
        SArReady = 1'b0;
        if (State == StIdle) begin
            if (SAwValid && SArValid) begin
                if (PreferRead) SArReady = 1'b1;
                else             SAwReady = 1'b1;
            end else if (SAwValid) begin
                SAwReady = 1'b1;
            end else if (SArValid) begin
                SArReady = 1'b1;
            end
        end
    end

    always_comb begin
        SWReady = (State == StWData) || (State == StWDrain);
        SBValid = (State == StWResp);
        SBResp  = TxnResp;
        SRValid = (State == StRResp) || (State == StErrResp);
        SRData  = (State == StErrResp) ? 32'd0 : RespData;
        SRResp  = TxnResp;
        SRLast  = RespLast;
    end

    // APB payload is entirely registered before entering setup.  No input
    // signal is allowed to affect it while PENABLE and PSEL are asserted.
    always_comb begin
        Paddr   = TxnAddr;
        Pwrite  = (State == StWSetup) || (State == StWAccess);
        Pwdata  = TxnWData;
        Pstrb   = Pwrite ? WriteStrobe(TxnAddr[1:0], TxnSize) : 4'b0000;
        Psel    = (State == StWSetup) || (State == StWAccess) ||
                  (State == StRSetup) || (State == StRAccess);
        Penable = (State == StWAccess) || (State == StRAccess);
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            State      <= StIdle;
            PreferRead <= 1'b0;
            TxnAddr   <= 32'd0;
            TxnSize   <= 3'd0;
            TxnBurst  <= 2'd0;
            TxnLen    <= 8'd0;
            TxnCount  <= 9'd0;
            TxnWData  <= 32'd0;
            TxnWLast  <= 1'b0;
            TxnResp   <= RespOkay;
            RespData  <= 32'd0;
            RespLast  <= 1'b0;
        end else begin
            case (State)
                StIdle: begin
                    if (SAwValid && SAwReady) begin
                        TxnAddr  <= SAwAddr;
                        TxnSize  <= SAwSize;
                        TxnBurst <= SAwBurst;
                        TxnLen   <= SAwLen;
                        TxnCount <= 9'd0;
                        // A legal write starts with an OKAY accumulator;
                        // APB errors and WLAST shape errors can only upgrade
                        // it to SLVERR as subsequent beats complete.
                        TxnResp  <= AwLegal ? RespOkay : AwError;
                        if (AwLegal) State <= StWData;
                        else          State <= StWDrain;
                    end else if (SArValid && SArReady) begin
                        TxnAddr  <= SArAddr;
                        TxnSize  <= SArSize;
                        TxnBurst <= SArBurst;
                        TxnLen   <= SArLen;
                        TxnCount <= 9'd0;
                        TxnResp  <= ArError;
                        RespLast <= (SArLen == 8'd0);
                        if (ArLegal) State <= StRSetup;
                        else          State <= StErrResp;
                    end
                end

                StWData: begin
                    if (SWValid && SWReady) begin
                        TxnWData <= SWData;
                        TxnWLast <= SWLast;
                        State <= StWSetup;
                    end
                end

                StWDrain: begin
                    if (SWValid && SWReady) begin
                        if (SWLast || (TxnCount == {1'b0, TxnLen})) begin
                            // An invalid shape never reaches APB, but the
                            // data channel is drained to its declared end.
                            State <= StWResp;
                        end else begin
                            TxnCount <= TxnCount + 9'd1;
                        end
                    end
                end

                StWSetup: begin
                    State <= StWAccess;
                end

                StWAccess: begin
                    if (Pready) begin
                        if ((TxnCount == {1'b0, TxnLen}) || TxnWLast) begin
                            if (Pslverr || (TxnResp == RespSlverr) ||
                                ((TxnCount < {1'b0, TxnLen}) && TxnWLast) ||
                                ((TxnCount == {1'b0, TxnLen}) && !TxnWLast))
                                TxnResp <= RespSlverr;
                            else
                                TxnResp <= RespOkay;
                            State <= StWResp;
                        end else begin
                            // Keep a response error from an earlier APB
                            // beat sticky across the remainder of the burst.
                            if (Pslverr || (TxnResp == RespSlverr))
                                TxnResp <= RespSlverr;
                            else
                                TxnResp <= RespOkay;
                            TxnCount <= TxnCount + 9'd1;
                            if (TxnBurst == 2'b01)
                                TxnAddr <= TxnAddr + (32'd1 << TxnSize);
                            State <= StWData;
                        end
                    end
                end

                StWResp: begin
                    if (SBReady) begin
                        State <= StIdle;
                        PreferRead <= ~PreferRead;
                    end
                end

                StRSetup: begin
                    State <= StRAccess;
                end

                StRAccess: begin
                    if (Pready) begin
                        RespData <= AlignedReadData(Prdata, TxnAddr[1:0], TxnSize);
                        TxnResp  <= Pslverr ? RespSlverr : RespOkay;
                        RespLast <= (TxnCount == {1'b0, TxnLen});
                        State <= StRResp;
                    end
                end

                StRResp: begin
                    if (SRReady) begin
                        if (RespLast) begin
                            State <= StIdle;
                            PreferRead <= ~PreferRead;
                        end else begin
                            TxnCount <= TxnCount + 9'd1;
                            if (TxnBurst == 2'b01)
                                TxnAddr <= TxnAddr + (32'd1 << TxnSize);
                            State <= StRSetup;
                        end
                    end
                end

                StErrResp: begin
                    if (SRReady) begin
                        if (RespLast) begin
                            State <= StIdle;
                            PreferRead <= ~PreferRead;
                        end else begin
                            TxnCount <= TxnCount + 9'd1;
                            RespLast <= (TxnCount + 9'd1 == {1'b0, TxnLen});
                        end
                    end
                end

                default: State <= StIdle;
            endcase
        end
    end

endmodule

`default_nettype wire
