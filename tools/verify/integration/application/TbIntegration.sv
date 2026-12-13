`default_nettype none

// Application CPU-free foundation integration test.
//
// This environment deliberately uses only the public cpu_* AXI boundary.  In
// particular, SRAM, DMA payload memory and UART FIFOs are never modified
// hierarchically by the test.  A small serial driver/decoder is included for
// the UART path; the other paths use the same transaction-level AXI master
// for setup and observation.
/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off BLKSEQ */
/* verilator lint_off INITIALDLY */
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off PROCASSINIT */

module TbIntegration;
    localparam logic [31:0] SramBase = 32'h2000_0000;
    localparam logic [31:0] ApbBase  = 32'h4000_0000;
    localparam logic [31:0] FirBase  = 32'h4002_0000;
    localparam logic [31:0] DmaBase  = 32'h4003_0000;
    localparam logic [31:0] UartData = 32'h4000_4000;
    localparam logic [1:0] Okay   = 2'b00;
    localparam logic [1:0] Slverr = 2'b10;
    localparam logic [1:0] Decerr = 2'b11;
    localparam int Timeout = 3000;
    localparam logic [31:0] Seed = 32'h5eed_0505;

    logic               ACLK = 1'b0, ARESETn = 1'b0;
    always #5 ACLK = ~ACLK;

    logic               CpuAwValid, CpuAwReady;
    logic        [31:0] CpuAwAddr; logic [2:0] CpuAwSize; logic [1:0] CpuAwBurst; logic [7:0] CpuAwLen;
    logic               CpuWValid, CpuWReady; logic [31:0] CpuWData; logic CpuWLast;
    logic               CpuBValid, CpuBReady; logic [1:0] CpuBResp;
    logic               CpuArValid, CpuArReady;
    logic        [31:0] CpuArAddr; logic [2:0] CpuArSize; logic [1:0] CpuArBurst; logic [7:0] CpuArLen;
    logic               CpuRValid, CpuRReady; logic [31:0] CpuRData; logic [1:0] CpuRResp; logic CpuRLast;
    logic               UartRxPin, UartTxPin;
    logic               DmaIrq, FirIrq, UartTxIrq, UartRxIrq, UartErrIrq, UartIrq;
    logic               UartTxReq, UartRxReq;

    SocSystem Dut (
        /* verilator lint_off PINCONNECTEMPTY */
        .SdClk(), .SdCsN(), .SdMosi(), .SdMiso(1'b1),
        /* verilator lint_on PINCONNECTEMPTY */
        .ACLK, .ARESETn,
        .CpuAwValid, .CpuAwReady, .CpuAwAddr, .CpuAwSize, .CpuAwBurst, .CpuAwLen,
        .CpuWValid, .CpuWReady, .CpuWData, .CpuWLast, .CpuBValid, .CpuBReady, .CpuBResp,
        .CpuArValid, .CpuArReady, .CpuArAddr, .CpuArSize, .CpuArBurst, .CpuArLen,
        .CpuRValid, .CpuRReady, .CpuRData, .CpuRResp, .CpuRLast,
        .RxClk(1'b0), .RxResetN(1'b0), .RxValid(1'b0), .RxError(1'b0), .RxData(8'd0),
        .NetClk(ACLK), .NetResetN(ARESETn),
        .AdcData(16'd0), .AdcBusy(1'b0), .AdcFirst(1'b0),
        .AdcCsN(), .AdcReadN(), .AdcConvst(), .AdcReset(), .NetTxValid(), .NetTxData(),
        .UartRxPin, .UartTxPin, .DmaIrq, .FirIrq, .UartTxIrq, .UartRxIrq,
        .UartErrIrq, .UartIrq, .UartTxReq, .UartRxReq
        );


    integer             Errors = 0;
    integer             CycleCount = 0;
    integer             DmaReadEvents = 0, DmaWriteEvents = 0;
    integer             DmaReadPay = 0, DmaWritePay = 0;
    integer             CpuStabilityErrors = 0;
    integer             CpuBStalls = 0, CpuRStalls = 0, CpuDmaCompete = 0;
    integer             CpuRrun = 0, CpuRmaxRun = 0;
    integer             DmaReadBytes = 0, DmaWriteBytes = 0;
    logic        [31:0] RandState = Seed;
    function automatic [31:0] LfsrNext(input [31:0] X);
        LfsrNext = {X[30:0], X[31] ^ X[21] ^ X[1] ^ X[0]};
    endfunction
    function automatic integer AxiPayloadBytes(input logic [7:0] Axlen,
                                                                                                input logic  [2:0]  Axsize);
        AxiPayloadBytes = (Axlen + 1) * (1 << Axsize);
    endfunction

    // READY/VALID stability monitor for the externally driven CPU channels.
    logic               AwHold, WHold, ArHold, CpuRhold;
    logic        [31:0] RholdDataQ;
    logic        [1:0]  RholdRespQ;
    logic               RholdLastQ;
    logic               CpuAwFire, CpuWFire, CpuArFire, CpuBFire, CpuRFire;
    logic        [31:0] CpuRDataQ; logic [1:0] CpuBresp2Q, CpuRRespQ; logic CpuRLastQ;
    logic        [31:0] AwAddrQ, WDataQ, ArAddrQ;
    logic        [7:0]  AwLenQ, ArLenQ; logic [2:0] AwSizeQ, ArSizeQ;
    always @(posedge ACLK) begin
        CpuAwFire = CpuAwValid && CpuAwReady;
        CpuWFire  = CpuWValid && CpuWReady;
        CpuArFire = CpuArValid && CpuArReady;
        CpuBFire  = CpuBValid && CpuBReady;
        CpuRFire  = CpuRValid && CpuRReady;
        CpuBresp2Q  = CpuBResp;
        CpuRDataQ   = CpuRData;
        CpuRRespQ   = CpuRResp;
        CpuRLastQ   = CpuRLast;
        if (CpuRFire) begin
            CpuRrun = CpuRrun + 1;
            if (CpuRrun > CpuRmaxRun) CpuRmaxRun = CpuRrun;
        end else begin
            CpuRrun = 0;
        end
        if (CpuRhold && (!CpuRValid || CpuRData !== RholdDataQ ||
                CpuRResp !== RholdRespQ || CpuRLast !== RholdLastQ)) begin
            CpuStabilityErrors = CpuStabilityErrors + 1;
            $display("[FAIL] CPU R payload changed under backpressure");
        end
        CpuRhold = CpuRValid && !CpuRReady;
        RholdDataQ = CpuRData;
        RholdRespQ = CpuRResp;
        RholdLastQ = CpuRLast;
        CycleCount = CycleCount + 1;
        RandState = LfsrNext(RandState);
        if (Dut.DmaMArValid && Dut.DmaMArReady) DmaReadEvents = DmaReadEvents + 1;
        if (Dut.DmaMArValid && Dut.DmaMArReady)
            DmaReadBytes = DmaReadBytes + AxiPayloadBytes(Dut.DmaMArLen,Dut.DmaMArSize);
        if (Dut.DmaMAwValid && Dut.DmaMAwReady) DmaWriteEvents = DmaWriteEvents + 1;
        if (Dut.DmaMAwValid && Dut.DmaMAwReady)
            DmaWriteBytes = DmaWriteBytes + AxiPayloadBytes(Dut.DmaMAwLen,Dut.DmaMAwSize);
        if (CpuBValid && !CpuBReady) CpuBStalls = CpuBStalls + 1;
        if (CpuRValid && !CpuRReady) CpuRStalls = CpuRStalls + 1;
        if ((CpuArFire || CpuAwFire) &&
                (Dut.DmaMArValid || Dut.DmaMAwValid))
            CpuDmaCompete = CpuDmaCompete + 1;
        if (AwHold && (!CpuAwValid || CpuAwAddr !== AwAddrQ || CpuAwLen !== AwLenQ || CpuAwSize !== AwSizeQ)) begin
            CpuStabilityErrors = CpuStabilityErrors + 1; $display("[FAIL] AW payload changed under backpressure");
        end
        if (WHold && (!CpuWValid || CpuWData !== WDataQ)) begin
            CpuStabilityErrors = CpuStabilityErrors + 1; $display("[FAIL] W payload changed under backpressure");
        end
        if (ArHold && (!CpuArValid || CpuArAddr !== ArAddrQ || CpuArLen !== ArLenQ || CpuArSize !== ArSizeQ)) begin
            CpuStabilityErrors = CpuStabilityErrors + 1; $display("[FAIL] AR payload changed under backpressure");
        end
        AwHold <= CpuAwValid && !CpuAwReady; AwAddrQ <= CpuAwAddr; AwLenQ <= CpuAwLen; AwSizeQ <= CpuAwSize;
        WHold <= CpuWValid && !CpuWReady; WDataQ <= CpuWData;
        ArHold <= CpuArValid && !CpuArReady; ArAddrQ <= CpuArAddr; ArLenQ <= CpuArLen; ArSizeQ <= CpuArSize;
    end

    task automatic Fail(input string Msg);
        begin Errors = Errors + 1; $display("[FAIL @%0t] %s", $time, Msg); $fatal(1, "soc integration failure"); end
    endtask
    task automatic CheckResp(input logic [1:0] Got, input logic [1:0] Want, input string Msg);
        if (Got !== Want) Fail($sformatf("%s got=%b want=%b", Msg, Got, Want));
    endtask
    task automatic WaitCycles(input int N);
        repeat (N) @(posedge ACLK);
    endtask

    task automatic WaitBResponse(output logic [1:0] Resp, input string Label);
        int                 N;
        begin
            // Force an initial bubble, then apply a deterministic LFSR pattern.
            // This exercises BVALID hold and makes the measured stall count
            // independent of simulator scheduling.
            @(negedge ACLK); CpuBReady=1'b0;
            N=0;
            while (1) begin
                @(posedge ACLK); #1;
                if (CpuBFire) break;
                N=N+1; if(N>Timeout) Fail($sformatf("%s B timeout",Label));
                @(negedge ACLK);
                RandState = LfsrNext(RandState);
                CpuBReady = (RandState[2:0] != 3'b000);
            end
            Resp=CpuBresp2Q; @(negedge ACLK); CpuBReady=1'b0;
        end
    endtask

    task automatic CpuWrite(input logic [31:0] Addr, input logic [31:0] Data,
                                                      input logic  [2:0]  Size, input logic [1:0] Burst,
                                                      input logic  [7:0]  Len, output logic [1:0] Resp);
        int                 N; int I;
        begin
            @(negedge ACLK);
            CpuAwAddr=Addr; CpuAwSize=Size; CpuAwBurst=Burst; CpuAwLen=Len; CpuAwValid=1'b1;
            N=0; while (1) begin @(posedge ACLK); #1; if (CpuAwFire) break; N=N+1; if(N>Timeout) Fail("CPU AW timeout"); end
            @(negedge ACLK); CpuAwValid=1'b0;
            CpuWValid=1'b1;
            for (I=0;I<=Len;I=I+1) begin
                CpuWData=Data + I; CpuWLast=(I==Len); N=0;
                while (1) begin @(posedge ACLK); #1; if (CpuWFire) break; N=N+1; if(N>Timeout) Fail("CPU W timeout"); end
                @(negedge ACLK);
            end
            CpuWValid=1'b0; CpuWLast=1'b0;
            WaitBResponse(Resp,"CPU single");
        end
    endtask

    task automatic CpuWriteWords(input logic [31:0] Addr, input logic [31:0] WordsLocal[], input int Count, output logic [1:0] Resp);
        int                 N; int I;
        begin
            @(negedge ACLK);
            CpuAwAddr=Addr; CpuAwSize=3'd2; CpuAwBurst=2'b01; CpuAwLen=Count-1; CpuAwValid=1'b1;
            N=0; while (1) begin @(posedge ACLK); #1; if (CpuAwFire) break; N=N+1; if(N>Timeout) Fail("CPU burst AW timeout"); end
            @(negedge ACLK); CpuAwValid=1'b0; CpuWValid=1'b1;
            for(I=0;I<Count;I=I+1) begin
                CpuWData=WordsLocal[I]; CpuWLast=(I==Count-1); N=0;
                while(1) begin @(posedge ACLK); #1; if(CpuWFire) break; N=N+1; if(N>Timeout) Fail("CPU burst W timeout"); end
                @(negedge ACLK);
            end
            CpuWValid=0; CpuWLast=0;
            WaitBResponse(Resp,"CPU burst");
        end
    endtask

    task automatic CpuRead(input logic [31:0] Addr, input logic [2:0] Size,
                                                    input logic  [1:0]  Burst, input logic [7:0] Len,
                                                    output logic [1:0]  Resp);
        int                 N; int I;
        begin
            @(negedge ACLK);
            CpuArAddr=Addr; CpuArSize=Size; CpuArBurst=Burst; CpuArLen=Len; CpuArValid=1;
            N=0; while(1) begin @(posedge ACLK); #1; if(CpuArFire) break; N=N+1; if(N>Timeout) Fail("CPU AR timeout"); end
            @(negedge ACLK); CpuArValid=0; CpuRReady=0;
            for(I=0;I<=Len;I=I+1) begin
                N=0;
                while(1) begin
                    @(negedge ACLK);
                    RandState = LfsrNext(RandState);
                    CpuRReady = (RandState[3:0] != 4'b0000);
                    @(posedge ACLK); #1;
                    if(CpuRFire) break;
                    N=N+1; if(N>Timeout) Fail("CPU R timeout");
                end
                Rd[I]=CpuRDataQ; Resp=CpuRRespQ;
                if (CpuRLastQ !== (I==Len)) Fail($sformatf("CPU RLAST mismatch i=%0d len=%0d rlast=%b data=%08x",I,Len,CpuRLastQ,CpuRDataQ));
            end
            @(negedge ACLK); CpuRReady=0;
        end
    endtask

    task automatic CsrWrite(input logic [31:0] A, input logic [31:0] D);
        logic        [1:0]  R; begin CpuWrite(A,D,3'd2,2'b00,0,R); CheckResp(R,Okay,"CSR write"); end
    endtask
    task automatic CsrWriteResp(input logic [31:0] A, input logic [31:0] D, input logic [1:0] E);
        logic        [1:0]  R; begin CpuWrite(A,D,3'd2,2'b00,0,R); CheckResp(R,E,"CSR write response"); end
    endtask
    task automatic CsrRead(input logic [31:0] A, output logic [31:0] D);
        logic        [1:0]  R; begin CpuRead(A,3'd2,2'b00,0,R); CheckResp(R,Okay,"CSR read"); D=Rd[0]; end
    endtask
    task automatic DmaWrite(input int Ch, input int Off, input logic [31:0] D);
        CsrWrite(DmaBase + 32'h100 + Ch*32'h80 + Off,D);
    endtask
    task automatic DmaWaitDone(input int Ch);
        logic        [31:0] St, Code; int N;
        begin
            N=0; St=0;
            while ((St[4]===1'b0) && (St[5]===1'b0)) begin
                CsrRead(DmaBase+32'h100+Ch*32'h80+32'h24,St);
                WaitCycles(1); N=N+1;
                if(N>Timeout) Fail($sformatf("DMA%0d completion timeout status=%08x",Ch,St));
            end
            if(St[5]) begin
                CsrRead(DmaBase+32'h100+Ch*32'h80+32'h50,Code);
                Fail($sformatf("DMA%0d reported error status=%08x code=%0d",Ch,St,Code));
            end
        end
    endtask

    task automatic UartWrite(input int Off, input logic [31:0] D); begin CsrWrite(ApbBase+32'h4000+Off,D); end endtask

    // 8-N-1 serial stimulus. BAUD_DIV=0 means 16 ACLK cycles/bit.
    task automatic UartSendByte(input logic [7:0] B);
        int                 K; begin UartRxPin=0; repeat(16) @(posedge ACLK); for(K=0;K<8;K=K+1) begin UartRxPin=B[K]; repeat(16) @(posedge ACLK); end UartRxPin=1; repeat(16) @(posedge ACLK); end
    endtask

    logic               UartRxArmed, UartRxDone;
    logic        [7:0]  UartTxSeen[0:3];
    // Arm before DMA START while TXD is demonstrably idle-high. Each byte then
    // waits for a fresh high-to-low start transition and samples at bit center.
    task automatic UartRecvStream4;
        int                 K, J, N;
        begin
            UartRxArmed = 1'b0;
            UartRxDone = 1'b0;
            N = 0;
            while (UartTxPin !== 1'b1) begin @(posedge ACLK); N=N+1; if(N>Timeout) Fail("UART TX idle-high arm timeout"); end
            UartRxArmed = 1'b1;
            for (J=0; J<4; J=J+1) begin
                N = 0;
                while (UartTxPin !== 1'b0) begin @(posedge ACLK); N=N+1; if(N>Timeout) Fail($sformatf("UART TX byte %0d start timeout",J)); end
                // Falling edge marks the start-bit boundary; data bit 0 is centered
                // 1.5 bit periods later (8 + 16 cycles at BAUD_DIV=0).
                repeat(24) @(posedge ACLK);
                for (K=0; K<8; K=K+1) begin UartTxSeen[J][K] = UartTxPin; repeat(16) @(posedge ACLK); end
                if (UartTxPin !== 1'b1) Fail($sformatf("UART TX byte %0d stop bit error",J));
            end
            UartRxDone = 1'b1;
        end
    endtask

    logic        [31:0] WordsA[0:255]; logic [31:0] Rd[0:255];
    logic        [7:0]  UartBytes[0:3];
    logic        [1:0]  Rr;
    integer             I;

    initial begin
        CpuAwValid=0; CpuWValid=0; CpuWLast=0; CpuBReady=0; CpuArValid=0; CpuRReady=0;
        CpuRhold=0; RholdDataQ=0; RholdRespQ=0; RholdLastQ=0;
        CpuAwAddr=0; CpuAwSize=0; CpuAwBurst=0; CpuAwLen=0; CpuWData=0;
        CpuArAddr=0; CpuArSize=0; CpuArBurst=0; CpuArLen=0; UartRxPin=1;
        repeat(5) @(posedge ACLK); ARESETn=1; repeat(3) @(posedge ACLK);

        // 1. Real SRAM burst path and terminating DECERR slot.
        for(I=0;I<8;I=I+1) WordsA[I]=32'h1000_0000+I*32'h0101_0101;
        CpuWriteWords(SramBase+32'h20,WordsA,8,Rr); CheckResp(Rr,Okay,"SRAM burst write");
        CpuRead(SramBase+32'h20,3'd2,2'b01,7,Rr); CheckResp(Rr,Okay,"SRAM burst read");
        if (CpuRmaxRun < 2)
            Fail($sformatf("CPU read test did not observe consecutive R handshakes max_run=%0d",CpuRmaxRun));
        $display("CPU R handshake coverage: consecutive_max=%0d",CpuRmaxRun);
        for(I=0;I<8;I=I+1) if(Rd[I]!==WordsA[I]) Fail($sformatf("SRAM mismatch beat %0d",I));
        CpuWrite(SramBase+32'h40,32'hdead_beef,3'd2,2'b00,0,Rr); CheckResp(Rr,Okay,"SRAM single write");
        CpuRead(32'h4001_0000,3'd2,2'b00,0,Rr); CheckResp(Rr,Decerr,"unimplemented slot DECERR read");

        // 2. DMA memory-to-memory, using only its CSR AXI port for configuration.
        // The 512-byte transfer is deliberately long enough to overlap a CPU
        // SRAM read.  Both transactions are checked through public AXI responses.
        for(I=0;I<128;I=I+1) WordsA[I]=32'hA500_0000+I*32'h0102_0304;
        CpuWriteWords(SramBase+32'h1000,WordsA,128,Rr);
        CsrWrite(DmaBase+32'h008,32'h1); // GLOBAL_ENABLE
        DmaWrite(0,32'h00,SramBase+32'h1000); DmaWrite(0,32'h04,SramBase+32'h2000);
        DmaWrite(0,32'h08,512); DmaWrite(0,32'h0c,32'h0000_00b0); DmaWrite(0,32'h20,1);
        // This read is issued while channel 0 is active and targets the same
        // SRAM slave, exercising crossbar arbitration and response ownership.
        CpuRead(SramBase+32'h1000,3'd2,2'b01,63,Rr); CheckResp(Rr,Okay,"CPU/DMA competing SRAM read");
        for(I=0;I<64;I=I+1) if(Rd[I]!==WordsA[I]) Fail($sformatf("CPU/DMA overlap read mismatch %0d",I));
        DmaWaitDone(0);
        CpuRead(SramBase+32'h2100,3'd2,2'b01,63,Rr); CheckResp(Rr,Okay,"DMA SRAM destination read");
        for(I=0;I<64;I=I+1) if(Rd[I]!==WordsA[64+I]) Fail($sformatf("DMA memory copy mismatch %0d",64+I));

        // 4. UART RX FIFO -> DMA -> SRAM and SRAM -> DMA -> UART TX. Baud 0 is
        // intentionally chosen to keep this deterministic regression short.
        UartWrite(32'h00c,0); UartWrite(32'h008,3); // TX/RX enable, no parity
        UartBytes[0]=8'h31; UartBytes[1]=8'ha6; UartBytes[2]=8'h00; UartBytes[3]=8'h7f;
        DmaWrite(3,32'h04,SramBase+32'h400); DmaWrite(3,32'h08,4); DmaWrite(3,32'h0c,32'h0000_00a2); DmaWrite(3,32'h20,1);
        for(I=0;I<4;I=I+1) UartSendByte(UartBytes[I]);
        DmaWaitDone(3); CpuRead(SramBase+32'h400,3'd2,2'b00,0,Rr); CheckResp(Rr,Okay,"UART RX DMA readback");
        for(I=0;I<4;I=I+1) if(Rd[0][I*8 +: 8]!==UartBytes[I]) Fail($sformatf("UART RX byte mismatch %0d",I));
        WordsA[0]={8'h00,8'h00,8'h5a,8'hc3}; CpuWriteWords(SramBase+32'h440,WordsA,1,Rr);
        DmaWrite(4,32'h00,SramBase+32'h440); DmaWrite(4,32'h08,4); DmaWrite(4,32'h0c,32'h0000_0098);
        fork begin UartRecvStream4(); end join_none
        I=0; while (!UartRxArmed) begin @(posedge ACLK); I=I+1; if(I>Timeout) Fail("UART TX capture arm timeout"); end
        DmaWrite(4,32'h20,1);
        I=0; while (!UartRxDone) begin @(posedge ACLK); I=I+1; if(I>Timeout) Fail("UART TX capture timeout"); end
        for(I=0;I<4;I=I+1) if(UartTxSeen[I]!==WordsA[0][I*8 +: 8]) Fail($sformatf("UART TX byte mismatch %0d got=%02x",I,UartTxSeen[I]));
        DmaWaitDone(4);

        // Missing accelerators and external memory must terminate normally.
        CpuRead(FirBase,3'd2,2'b00,0,Rr); CheckResp(Rr,Okay,"application register ID read");
        CpuWrite(FirBase,32'h1234,3'd2,2'b00,0,Rr); CheckResp(Rr,Slverr,"read-only application ID write");
        CpuRead(32'h6000_0000,3'd2,2'b00,0,Rr); CheckResp(Rr,Decerr,"unused external memory read");

        if (CpuStabilityErrors != 0) Fail("CPU ready/valid stability monitor found a violation");
        if (CpuBStalls == 0 || CpuRStalls == 0) Fail("seeded CPU B/R backpressure did not stall");
        if (CpuDmaCompete == 0) Fail("long DMA run did not present a CPU/DMA SRAM competition request");
        $display("PASS: Application foundation integration seed=%08x cycles=%0d",Seed,CycleCount);
        $display("DMA: AR=%0d AW=%0d read_bytes=%0d write_bytes=%0d",DmaReadEvents,DmaWriteEvents,DmaReadBytes,DmaWriteBytes);
        $display("CPU: B_stalls=%0d R_stalls=%0d CPU_DMA_compete=%0d",CpuBStalls,CpuRStalls,CpuDmaCompete);
        $finish;
    end
endmodule

`default_nettype wire
