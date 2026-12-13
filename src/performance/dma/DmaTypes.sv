`default_nettype none

package DmaTypes;
    typedef enum logic [3:0] {
        EIdle, ECheck, EDescAr, EDescR, EDescValidate,
        EPrep, EMemory, EFir, EWideMemory, EFinish
    } EngineStateT;

    // Payloads are memory copy or the complete memory -> FIR -> memory flow.
    // The former UART and scalar stream endpoint encodings are reserved.
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic ValidPayloadCfg(
        input logic [31:0] Cfg,
        input logic [31:0] Length,
        input logic [31:0] SrcAddrLocal,
        input logic [31:0] DstAddrLocal,
        input logic        DescriptorMode
    );
        ValidPayloadCfg = Length != 0 && Cfg[3:0] == 0 &&
            SrcAddrLocal[1:0] == 0 && DstAddrLocal[1:0] == 0 &&
            Cfg[31:19] == 0 && Cfg[15:10] == 0 && !Cfg[6] &&
            (DescriptorMode ? Cfg[17] : (!Cfg[17] && !Cfg[16])) &&
            (Cfg[18] ? (Cfg[4] && Cfg[5] && !Length[0]) :
                       (!Cfg[9] && Cfg[4] == Cfg[5]));
    endfunction

    function automatic logic ValidLaunchCfg(input logic [31:0] Cfg);
        ValidLaunchCfg = (Cfg & ~32'h0000_01f0) == 0 && Cfg[6];
    endfunction

    function automatic logic ValidDescAddress(input logic [31:0] Address);
        ValidDescAddress = ((Address[31:16] == 16'h2000) ||
            ((Address >= 32'h6000_0000) && (Address <= 32'h6fff_ffff))) &&
            (Address[4:0] == 0);
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
endpackage

`default_nettype wire
