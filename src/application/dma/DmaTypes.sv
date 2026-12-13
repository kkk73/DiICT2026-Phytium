`default_nettype none

package DmaTypes;
    typedef enum logic [4:0] {
        EIdle, EDescAr, EDescR, EDescValidate,
        EPrep, ESrcAr, ESrcR, ESrcStream,
        EDstAw, EDstW, EDstB, EDstStream, ECommit, EFail
    } EngineStateT;

    localparam logic [1:0] EpMem = 2'd0;
    localparam logic [1:0] EpUart = 2'd2;

    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic ValidPayloadCfg(
        input  logic        [31:0]   Cfg,
        input  logic        [31:0]   Length,
        input  logic        [31:0]   SrcAddrLocal,
        input  logic        [31:0]   DstAddrLocal,
        input  logic                 DescriptorMode
    );
        logic       [1:0]  SrcEp, DstEp;
        begin
            SrcEp = Cfg[1:0];
            DstEp = Cfg[3:2];
            ValidPayloadCfg = (Length != 0) && ((SrcEp == EpMem) || (SrcEp == EpUart)) &&
                ((DstEp == EpMem) || (DstEp == EpUart)) &&
                ((SrcEp == EpMem) || (DstEp == EpMem)) &&
                ((SrcEp == EpMem) || (SrcAddrLocal == 0)) &&
                ((DstEp == EpMem) || (DstAddrLocal == 0)) &&
                ((SrcEp != EpMem) || (SrcAddrLocal[1:0] == 0)) &&
                ((DstEp != EpMem) || (DstAddrLocal[1:0] == 0)) &&
                ((SrcEp != EpMem) || !DescriptorMode || (SrcAddrLocal[31:28] == 4'h0 ||
                                         SrcAddrLocal[31:28] == 4'h2)) &&
                ((DstEp != EpMem) || !DescriptorMode || (DstAddrLocal[31:28] == 4'h2)) &&
                !Cfg[9] && !Cfg[10] && !Cfg[18] && // Removed FIR controls are reserved.
                (Cfg[31:19] == 0) &&
                (Cfg[14:11] == 0) &&
                (DescriptorMode ? (Cfg[17] && !Cfg[6] && !Cfg[18]) :
                                   (!Cfg[6] && !Cfg[17] && !Cfg[11] && !Cfg[15] && !Cfg[16]));
            if ((SrcEp == EpMem) && (DstEp == EpMem))
                ValidPayloadCfg = ValidPayloadCfg && (Cfg[4] == Cfg[5]);
        end
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    function automatic logic ValidDescAddress(input logic [31:0] Address);
        ValidDescAddress = (Address >= 32'h2000_0000) && (Address <= 32'h2000_ffe0) &&
            (Address[4:0] == 0);
    endfunction

    function automatic logic [31:0] SatAdd32(
        input  logic        [31:0]   Value,
        input  logic        [31:0]   Amount
    );
        SatAdd32 = (Value > (32'hffff_ffff - Amount)) ? 32'hffff_ffff : Value + Amount;
    endfunction

    function automatic logic [31:0] PlaceWData(
        input  logic        [1:0]    Lane,
        input  logic        [2:0]    Size,
        input  logic        [31:0]   Payload
    );
        logic       [5:0]  ShiftBits;
        begin
            case (Size)
                3'd0: ShiftBits = {4'd0, Lane} << 3;
                3'd1: ShiftBits = {5'd0, Lane[1]} << 4;
                default: ShiftBits = 6'd0;
            endcase
            PlaceWData = Payload << ShiftBits;
        end
    endfunction
endpackage

`default_nettype wire
