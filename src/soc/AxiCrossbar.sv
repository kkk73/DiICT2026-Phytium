`default_nettype none

// Two-master, eight-slave AXI subset crossbar used by the DiICT2026 SoC.
// The module deliberately has no ID or WSTRB ports; one transaction is
// tracked per master and direction.
module AxiCrossbar #(
    // 默认保留原地址图；分时钟系统可把多个地址窗送到同一个远端接口。
    parameter logic [7:0][3:0] SlotMap = 32'h76543210,
    parameter bit FastAddressCheck = 1'b0
) (
    input logic        ACLK,
    input logic        ARESETn,

    input logic  [1:0] MAwValid,
    output logic [1:0] MAwReady,
    input  logic [1:0][31:0] MAwAddr,
    input  logic [1:0][2:0]  MAwSize,
    input  logic [1:0][1:0]  MAwBurst,
    input  logic [1:0][7:0]  MAwLen,

    input logic  [1:0] MWValid,
    output logic [1:0] MWReady,
    input  logic [1:0][31:0] MWData,
    input logic  [1:0] MWLast,

    output logic [1:0] MBValid,
    input logic  [1:0] MBReady,
    output logic [1:0][1:0] MBResp,

    input logic  [1:0] MArValid,
    output logic [1:0] MArReady,
    input  logic [1:0][31:0] MArAddr,
    input  logic [1:0][2:0]  MArSize,
    input  logic [1:0][1:0]  MArBurst,
    input  logic [1:0][7:0]  MArLen,

    output logic [1:0] MRValid,
    input logic  [1:0] MRReady,
    output logic [1:0][31:0] MRData,
    output logic [1:0][1:0] MRResp,
    output logic [1:0] MRLast,

    output logic [7:0] SAwValid,
    input logic  [7:0] SAwReady,
    output logic [7:0][31:0] SAwAddr,
    output logic [7:0][2:0]  SAwSize,
    output logic [7:0][1:0]  SAwBurst,
    output logic [7:0][7:0]  SAwLen,

    output logic [7:0] SWValid,
    input logic  [7:0] SWReady,
    output logic [7:0][31:0] SWData,
    output logic [7:0] SWLast,

    input logic  [7:0] SBValid,
    output logic [7:0] SBReady,
    input  logic [7:0][1:0] SBResp,

    output logic [7:0] SArValid,
    input logic  [7:0] SArReady,
    output logic [7:0][31:0] SArAddr,
    output logic [7:0][2:0]  SArSize,
    output logic [7:0][1:0]  SArBurst,
    output logic [7:0][7:0]  SArLen,

    input logic  [7:0] SRValid,
    output logic [7:0] SRReady,
    input  logic [7:0][31:0] SRData,
    input  logic [7:0][1:0]  SRResp,
    input logic  [7:0] SRLast
);

    localparam logic [1:0] RespOkay  = 2'b00;
    localparam logic [1:0] RespSlverr = 2'b10;
    localparam logic [1:0] RespDecerr = 2'b11;

    typedef enum logic [2:0] { WIdle, WAw, WData, WWaitB } WstateT;
    typedef enum logic [1:0] { RIdle, RAr, RData } RstateT;

    WstateT Wstate [0:7];
    RstateT Rstate [0:7];
    logic        [7:0] WOwner;
    logic        [7:0] ROwner;
    logic        [7:0] WRr;
    logic        [7:0] RRr;

    // There can be at most one outstanding write/read transaction per
    // master.  Keep request metadata with that master; the per-slave state
    // still tracks routing and payload buffering.
    logic [1:0][31:0] WAddr;
    logic [1:0][2:0]  WSize;
    logic [1:0][1:0]  WBurst;
    logic [1:0][7:0]  WLen;
    logic [7:0][8:0]  WCount;
    logic        [7:0] WBad;
    logic        [7:0] WbufValid;
    logic [7:0][31:0] WbufData;
    logic        [7:0] WbufLast;
    logic        [7:0] WbValid;
    logic [7:0][1:0]  WbResp;

    logic [1:0][31:0] RAddr;
    logic [1:0][2:0]  RSize;
    logic [1:0][1:0]  RBurst;
    logic [1:0][7:0]  RLen;
    logic [7:0][8:0]  RCount;
    logic        [7:0] RbufValid;
    logic [7:0][31:0] RbufData;
    logic [7:0][1:0]  RbufResp;
    logic        [7:0] RbufLast;

    logic        [1:0] ErrwActive;
    logic        [1:0] ErrwBValid;
    logic [1:0][1:0] ErrwBaseResp;
    logic [1:0][1:0] ErrwResp;
    logic [1:0][7:0] ErrwLen;
    logic [1:0][8:0] ErrwCount;
    logic        [1:0] ErrwBad;

    logic        [1:0] ErrrActive;
    logic [1:0][1:0] ErrrResp;
    logic [1:0][7:0] ErrrLen;
    logic [1:0][8:0] ErrrCount;

    logic [1:0][3:0] AwSlave;
    logic [1:0][32:0] AwLastAddr;
    logic        [1:0] AwTargetValid;
    logic        [1:0] AwLegal;
    logic [1:0][1:0] AwError;
    logic [1:0][3:0] ArSlave;
    logic [1:0][32:0] ArLastAddr;
    logic        [1:0] ArTargetValid;
    logic        [1:0] ArLegal;
    logic [1:0][1:0] ArError;

    logic        [1:0] WBusy;
    logic        [1:0] RBusy;
    integer            IAddr;
    integer            IBusy;
    integer            IAw;
    integer            IAr;
    integer            IOut;
    integer            J;

    function automatic logic [3:0] DecodeAddr(input logic [31:0] Address);
        begin
            casez (Address)
                32'h0000_????: DecodeAddr = SlotMap[0];
                32'h2000_????: DecodeAddr = SlotMap[1];
                32'h4000_????: DecodeAddr = SlotMap[2];
                32'h4001_????: DecodeAddr = SlotMap[3];
                32'h4002_????: DecodeAddr = SlotMap[4];
                32'h4003_????: DecodeAddr = SlotMap[5];
                32'h6???_????: DecodeAddr = SlotMap[6];
                32'hf000_0???: DecodeAddr = SlotMap[7];
                default:       DecodeAddr = 4'hf;
            endcase
        end
    endfunction

    // 合法 burst 不能跨 4 KiB，所以高速配置只需计算 13-bit 页内末字节。
    // 最高位记录跨页，随后直接拒绝；页内末地址仍沿用原来的地址译码检查。
    // 默认保留原算法，未启用高速配置的其他工程不改变实现选择。
    function automatic logic [32:0] LastByteAddr(
        input logic [31:0] Address,
        input logic [2:0] Size,
        input logic [1:0] Burst,
        input logic [7:0] Len
    );
        logic [12:0] Bytes, PageEnd;
        begin
            if (Size > 3'd2) begin
                LastByteAddr = {1'b0, Address};
            end else if (FastAddressCheck) begin
                Bytes = (Burst == 2'b01) ? (({5'd0, Len} + 13'd1) << Size) : (13'd1 << Size);
                PageEnd = {1'b0, Address[11:0]} + Bytes - 13'd1;
                LastByteAddr = {PageEnd[12], Address[31:12], PageEnd[11:0]};
            end else begin
                LastByteAddr = {1'b0, Address} + (33'd1 << Size) - 33'd1;
                if (Burst == 2'b01)
                    LastByteAddr = {1'b0, Address} + ({25'd0, Len} << Size) +
                        (33'd1 << Size) - 33'd1;
            end
        end
    endfunction

    // Address checks are shared by the read and write request paths.  The
    // extended arithmetic makes a 32-bit wrap an ordinary SLVERR boundary
    // violation instead of silently routing the wrapped address.
    always_comb begin
        for (IAddr = 0; IAddr < 2; IAddr = IAddr + 1) begin
            AwSlave[IAddr] = DecodeAddr(MAwAddr[IAddr]);
            ArSlave[IAddr] = DecodeAddr(MArAddr[IAddr]);
            AwTargetValid[IAddr] = (AwSlave[IAddr] < 4'd8);
            ArTargetValid[IAddr] = (ArSlave[IAddr] < 4'd8);

            AwLastAddr[IAddr] = LastByteAddr(MAwAddr[IAddr], MAwSize[IAddr], MAwBurst[IAddr], MAwLen[IAddr]);
            ArLastAddr[IAddr] = LastByteAddr(MArAddr[IAddr], MArSize[IAddr], MArBurst[IAddr], MArLen[IAddr]);

            AwLegal[IAddr] = 1'b0;
            ArLegal[IAddr] = 1'b0;
            AwError[IAddr] = RespSlverr;
            ArError[IAddr] = RespSlverr;
            if (!AwTargetValid[IAddr]) AwError[IAddr] = RespDecerr;
            if (!ArTargetValid[IAddr]) ArError[IAddr] = RespDecerr;

            if (AwTargetValid[IAddr] &&
                (MAwSize[IAddr] <= 3'd2) &&
                ((MAwAddr[IAddr] & ((32'd1 << MAwSize[IAddr]) - 32'd1)) == 32'd0) &&
                ((MAwBurst[IAddr] == 2'b00) || (MAwBurst[IAddr] == 2'b01)) &&
                !AwLastAddr[IAddr][32] &&
                (AwLastAddr[IAddr][31:12] == MAwAddr[IAddr][31:12]) &&
                (DecodeAddr(AwLastAddr[IAddr][31:0]) == AwSlave[IAddr])) begin
                AwLegal[IAddr] = 1'b1;
                AwError[IAddr] = RespOkay;
            end
            if (ArTargetValid[IAddr] &&
                (MArSize[IAddr] <= 3'd2) &&
                ((MArAddr[IAddr] & ((32'd1 << MArSize[IAddr]) - 32'd1)) == 32'd0) &&
                ((MArBurst[IAddr] == 2'b00) || (MArBurst[IAddr] == 2'b01)) &&
                !ArLastAddr[IAddr][32] &&
                (ArLastAddr[IAddr][31:12] == MArAddr[IAddr][31:12]) &&
                (DecodeAddr(ArLastAddr[IAddr][31:0]) == ArSlave[IAddr])) begin
                ArLegal[IAddr] = 1'b1;
                ArError[IAddr] = RespOkay;
            end
        end
    end

    always_comb begin
        WBusy = ErrwActive;
        RBusy = ErrrActive;
        for (IBusy = 0; IBusy < 8; IBusy = IBusy + 1) begin
            if (Wstate[IBusy] != WIdle) WBusy[WOwner[IBusy]] = 1'b1;
            if (Rstate[IBusy] != RIdle) RBusy[ROwner[IBusy]] = 1'b1;
        end
    end

    // A request is granted only while a target is idle.  The address is
    // captured into the target's one-entry address buffer at this handshake,
    // so an external AWREADY cannot change the selected owner.
    always_comb begin
        MAwReady = 2'b00;
        for (IAw = 0; IAw < 8; IAw = IAw + 1) begin
            if (Wstate[IAw] == WIdle) begin
                if (MAwValid[0] && !WBusy[0] && AwLegal[0] && (AwSlave[0] == IAw[3:0]) &&
                    MAwValid[1] && !WBusy[1] && AwLegal[1] && (AwSlave[1] == IAw[3:0])) begin
                    if (WRr[IAw] == 1'b0) begin
                        MAwReady[0] = 1'b1;
                    end else begin
                        MAwReady[1] = 1'b1;
                    end
                end else if (MAwValid[0] && !WBusy[0] && AwLegal[0] && (AwSlave[0] == IAw[3:0])) begin
                    MAwReady[0] = 1'b1;
                end else if (MAwValid[1] && !WBusy[1] && AwLegal[1] && (AwSlave[1] == IAw[3:0])) begin
                    MAwReady[1] = 1'b1;
                end
            end
        end
        for (IAw = 0; IAw < 2; IAw = IAw + 1)
            if (MAwValid[IAw] && !WBusy[IAw] && !AwLegal[IAw]) MAwReady[IAw] = 1'b1;
    end

    always_comb begin
        MArReady = 2'b00;
        for (IAr = 0; IAr < 8; IAr = IAr + 1) begin
            if (Rstate[IAr] == RIdle) begin
                if (MArValid[0] && !RBusy[0] && ArLegal[0] && (ArSlave[0] == IAr[3:0]) &&
                    MArValid[1] && !RBusy[1] && ArLegal[1] && (ArSlave[1] == IAr[3:0])) begin
                    if (RRr[IAr] == 1'b0) begin
                        MArReady[0] = 1'b1;
                    end else begin
                        MArReady[1] = 1'b1;
                    end
                end else if (MArValid[0] && !RBusy[0] && ArLegal[0] && (ArSlave[0] == IAr[3:0])) begin
                    MArReady[0] = 1'b1;
                end else if (MArValid[1] && !RBusy[1] && ArLegal[1] && (ArSlave[1] == IAr[3:0])) begin
                    MArReady[1] = 1'b1;
                end
            end
        end
        for (IAr = 0; IAr < 2; IAr = IAr + 1)
            if (MArValid[IAr] && !RBusy[IAr] && !ArLegal[IAr]) MArReady[IAr] = 1'b1;
    end

    always_comb begin
        MWReady = 2'b00;
        MBValid = 2'b00;
        MBResp = '0;
        MRValid = 2'b00;
        MRData = '0;
        MRResp = '0;
        MRLast = 2'b00;

        SAwValid = '0;
        SAwAddr = '0;
        SAwSize = '0;
        SAwBurst = '0;
        SAwLen = '0;
        SWValid = '0;
        SWData = '0;
        SWLast = '0;
        SBReady = '0;
        SArValid = '0;
        SArAddr = '0;
        SArSize = '0;
        SArBurst = '0;
        SArLen = '0;
        SRReady = '0;

        for (IOut = 0; IOut < 2; IOut = IOut + 1) begin
            if (ErrwActive[IOut] && !ErrwBValid[IOut]) MWReady[IOut] = 1'b1;
            if (ErrwBValid[IOut]) begin
                MBValid[IOut] = 1'b1;
                MBResp[IOut] = ErrwResp[IOut];
            end
            if (ErrrActive[IOut]) begin
                MRValid[IOut] = 1'b1;
                MRData[IOut] = 32'd0;
                MRResp[IOut] = ErrrResp[IOut];
                MRLast[IOut] = (ErrrCount[IOut] == {1'b0, ErrrLen[IOut]});
            end
        end
        for (IOut = 0; IOut < 8; IOut = IOut + 1) begin
            if (Wstate[IOut] == WAw) begin
                SAwValid[IOut] = 1'b1;
                SAwAddr[IOut] = WAddr[WOwner[IOut]];
                SAwSize[IOut] = WSize[WOwner[IOut]];
                SAwBurst[IOut] = WBurst[WOwner[IOut]];
                SAwLen[IOut] = WLen[WOwner[IOut]];
            end
            if (Wstate[IOut] == WData && WbufValid[IOut]) begin
                SWValid[IOut] = 1'b1;
                SWData[IOut] = WbufData[IOut];
                SWLast[IOut] = WbufLast[IOut];
            end
            if (Wstate[IOut] == WData &&
                (!WbufValid[IOut] ||
                 (SWReady[IOut] && !WbufLast[IOut]))) begin
                // A non-final beat can leave and be replaced on one edge.
                // The buffered final beat must instead finish the burst.
                MWReady[WOwner[IOut]] = 1'b1;
            end
            if ((Wstate[IOut] == WWaitB) && !WbValid[IOut]) SBReady[IOut] = 1'b1;
            if (WbValid[IOut]) begin
                MBValid[WOwner[IOut]] = 1'b1;
                MBResp[WOwner[IOut]] = WbResp[IOut];
            end
            if (Rstate[IOut] == RAr) begin
                SArValid[IOut] = 1'b1;
                SArAddr[IOut] = RAddr[ROwner[IOut]];
                SArSize[IOut] = RSize[ROwner[IOut]];
                SArBurst[IOut] = RBurst[ROwner[IOut]];
                SArLen[IOut] = RLen[ROwner[IOut]];
            end
            if (Rstate[IOut] == RData) begin
                if (!RbufValid[IOut]) begin
                    SRReady[IOut] = 1'b1;
                end else if (!RbufLast[IOut] && MRReady[ROwner[IOut]]) begin
                    // Refill the one-entry buffer on the same edge that the
                    // current beat is consumed.  Do not accept a beat after
                    // the buffered final beat, even if the owner is ready.
                    SRReady[IOut] = 1'b1;
                end
            end
            if (RbufValid[IOut]) begin
                MRValid[ROwner[IOut]] = 1'b1;
                MRData[ROwner[IOut]] = RbufData[IOut];
                MRResp[ROwner[IOut]] = RbufResp[IOut];
                MRLast[ROwner[IOut]] = RbufLast[IOut];
            end
        end
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            for (J = 0; J < 8; J = J + 1) begin
                Wstate[J] <= WIdle;
                Rstate[J] <= RIdle;
                WOwner[J] <= 1'b0;
                ROwner[J] <= 1'b0;
                WRr[J] <= 1'b0;
                RRr[J] <= 1'b0;
                WCount[J] <= '0;
                WBad[J] <= 1'b0;
                WbufValid[J] <= 1'b0;
                WbufData[J] <= '0;
                WbufLast[J] <= 1'b0;
                WbValid[J] <= 1'b0;
                WbResp[J] <= RespOkay;
                RCount[J] <= '0;
                RbufValid[J] <= 1'b0;
                RbufData[J] <= '0;
                RbufResp[J] <= RespOkay;
                RbufLast[J] <= 1'b0;
            end
            for (J = 0; J < 2; J = J + 1) begin
                WAddr[J] <= '0;
                WSize[J] <= '0;
                WBurst[J] <= '0;
                WLen[J] <= '0;
                RAddr[J] <= '0;
                RSize[J] <= '0;
                RBurst[J] <= '0;
                RLen[J] <= '0;
            end
            ErrwActive <= '0;
            ErrwBValid <= '0;
            ErrwBaseResp <= '0;
            ErrwResp <= '0;
            ErrwLen <= '0;
            ErrwCount <= '0;
            ErrwBad <= '0;
            ErrrActive <= '0;
            ErrrResp <= '0;
            ErrrLen <= '0;
            ErrrCount <= '0;
        end else begin
            // Capture a legal or an internal-error write address.
            for (J = 0; J < 2; J = J + 1) begin
                if (MAwValid[J] && MAwReady[J]) begin
                    if (AwLegal[J]) begin
                        Wstate[AwSlave[J][2:0]] <= WAw;
                        WOwner[AwSlave[J][2:0]] <= J[0:0];
                        WAddr[J] <= MAwAddr[J];
                        WSize[J] <= MAwSize[J];
                        WBurst[J] <= MAwBurst[J];
                        WLen[J] <= MAwLen[J];
                        WCount[AwSlave[J][2:0]] <= 9'd0;
                        WBad[AwSlave[J][2:0]] <= 1'b0;
                        WbufValid[AwSlave[J][2:0]] <= 1'b0;
                        WbValid[AwSlave[J][2:0]] <= 1'b0;
                    end else begin
                        ErrwActive[J] <= 1'b1;
                        ErrwBValid[J] <= 1'b0;
                        ErrwBaseResp[J] <= AwError[J];
                        ErrwResp[J] <= AwError[J];
                        ErrwLen[J] <= MAwLen[J];
                        ErrwCount[J] <= 9'd0;
                        ErrwBad[J] <= 1'b0;
                    end
                end
                if (MArValid[J] && MArReady[J]) begin
                    if (ArLegal[J]) begin
                        Rstate[ArSlave[J][2:0]] <= RAr;
                        ROwner[ArSlave[J][2:0]] <= J[0:0];
                        RAddr[J] <= MArAddr[J];
                        RSize[J] <= MArSize[J];
                        RBurst[J] <= MArBurst[J];
                        RLen[J] <= MArLen[J];
                        RCount[ArSlave[J][2:0]] <= 9'd0;
                        RbufValid[ArSlave[J][2:0]] <= 1'b0;
                    end else begin
                        ErrrActive[J] <= 1'b1;
                        ErrrResp[J] <= ArError[J];
                        ErrrLen[J] <= MArLen[J];
                        ErrrCount[J] <= 9'd0;
                    end
                end
            end

            for (J = 0; J < 2; J = J + 1) begin
                if (ErrwActive[J] && !ErrwBValid[J] && MWValid[J] && MWReady[J]) begin
                    if (MWLast[J] != (ErrwCount[J] == {1'b0, ErrwLen[J]}))
                        ErrwBad[J] <= 1'b1;
                    if (MWLast[J] || (ErrwCount[J] == {1'b0, ErrwLen[J]})) begin
                        ErrwBValid[J] <= 1'b1;
                        ErrwResp[J] <= (ErrwBad[J] ||
                            (MWLast[J] != (ErrwCount[J] == {1'b0, ErrwLen[J]}))) ?
                            RespSlverr : ErrwBaseResp[J];
                    end else begin
                        ErrwCount[J] <= ErrwCount[J] + 9'd1;
                    end
                end
                if (ErrwBValid[J] && MBReady[J]) begin
                    ErrwActive[J] <= 1'b0;
                    ErrwBValid[J] <= 1'b0;
                end
                if (ErrrActive[J] && MRReady[J] && MRValid[J]) begin
                    if (ErrrCount[J] == {1'b0, ErrrLen[J]}) begin
                        ErrrActive[J] <= 1'b0;
                    end else begin
                        ErrrCount[J] <= ErrrCount[J] + 9'd1;
                    end
                end
            end

            for (J = 0; J < 8; J = J + 1) begin
                if ((Wstate[J] == WAw) && SAwReady[J])
                    Wstate[J] <= WData;
                if ((Wstate[J] == WData) && WbufValid[J] && SWReady[J]) begin
                    WbufValid[J] <= 1'b0;
                    if (WbufLast[J]) Wstate[J] <= WWaitB;
                end
                if ((Wstate[J] == WData) && MWValid[WOwner[J]] &&
                    MWReady[WOwner[J]]) begin
                    // Push after pop in NBA priority: a simultaneous refill
                    // keeps the buffer valid and replaces the old payload.
                    WbufValid[J] <= 1'b1;
                    WbufData[J] <= MWData[WOwner[J]];
                    WbufLast[J] <= MWLast[WOwner[J]] ||
                        (WCount[J] == {1'b0, WLen[WOwner[J]]});
                    if (MWLast[WOwner[J]] != (WCount[J] == {1'b0, WLen[WOwner[J]]}))
                        WBad[J] <= 1'b1;
                    WCount[J] <= WCount[J] + 9'd1;
                end
                if ((Wstate[J] == WWaitB) && !WbValid[J] && SBValid[J]) begin
                    WbValid[J] <= 1'b1;
                    WbResp[J] <= WBad[J] ? RespSlverr : SBResp[J];
                end
                if (WbValid[J] && MBReady[WOwner[J]]) begin
                    WbValid[J] <= 1'b0;
                    Wstate[J] <= WIdle;
                    WRr[J] <= ~WOwner[J];
                end

                if ((Rstate[J] == RAr) && SArReady[J])
                    Rstate[J] <= RData;
                if (Rstate[J] == RData) begin
                    if (SRValid[J] && SRReady[J]) begin
                        // This also handles pop+push: replacing the payload
                        // leaves the buffer valid for the next cycle.
                        RbufValid[J] <= 1'b1;
                        RbufData[J] <= SRData[J];
                        RbufResp[J] <= (SRLast[J] !=
                            (RCount[J] == {1'b0, RLen[ROwner[J]]})) ? RespSlverr : SRResp[J];
                        RbufLast[J] <= SRLast[J] ||
                            (RCount[J] == {1'b0, RLen[ROwner[J]]});
                        RCount[J] <= RCount[J] + 9'd1;
                    end else if (RbufValid[J] && MRReady[ROwner[J]]) begin
                        RbufValid[J] <= 1'b0;
                        if (RbufLast[J]) begin
                            Rstate[J] <= RIdle;
                            RRr[J] <= ~ROwner[J];
                        end
                    end
                end
            end
        end
    end

endmodule

`default_nettype wire
