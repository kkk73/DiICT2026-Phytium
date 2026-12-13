// Self-checking APB/UART verification.  The testbench intentionally drives
// APB access and the external RX pin independently so that FIFO, wait-state,
// error and serial framing behavior are all exercised without a model.
module TbApbUart;
    localparam int BaudDiv = 3;
    localparam int BitCycles = 16 * (BaudDiv + 1);
    localparam int TxFifoDepth = 4;
    localparam int RxFifoDepth = 8;

    logic                 Pclk;
    logic                 ApbResetN = 1'b0;
    logic                 Psel = 1'b0;
    logic                 Penable = 1'b0;
    logic                 Pwrite = 1'b0;
    logic          [31:0] Paddr = 32'b0;
    logic          [31:0] Pwdata = 32'b0;
    logic          [3:0]  Pstrb = 4'b0;
    logic                 Pready;
    logic          [31:0] Prdata;
    logic                 Pslverr;
    logic                 RxDrive = 1'b1;
    logic                 Loopback = 1'b0;
    wire                  Rx = Loopback ? Tx : RxDrive;
    wire                  Tx;
    wire                  TxIrq, RxIrq, ErrIrq, Irq;
    wire                  TxDmaReq, RxDmaReq;
    logic                 DmaTxValid = 1'b0;
    wire                  DmaTxReady;
    logic          [7:0]  DmaTxData = 8'h00;
    wire                  DmaRxValid;
    logic                 DmaRxReady = 1'b0;
    wire           [7:0]  DmaRxData;

    integer               Checks = 0;
    integer               Failures = 0;
    integer               ApbTransactions = 0;
    integer               ApbWaitCycles = 0;
    integer               ApbWaitTransactions = 0;
    integer               TxBytesChecked = 0;
    integer               RxBytesChecked = 0;
    integer               ErrorFramesChecked = 0;
    integer               BitPeriodChecks = 0;
    integer               RxPushChecks = 0;
    logic          [7:0]  LoopByte;
    logic          [7:0]  OverflowByte;
    integer               ByteValue;
    integer               I;

    Uart #(.TxFifoDepth(TxFifoDepth), .RxFifoDepth(RxFifoDepth)) Dut (
        .Pclk(Pclk), .ApbResetN(ApbResetN),
        .Psel(Psel), .Penable(Penable), .Pwrite(Pwrite),
        .Paddr(Paddr), .Pwdata(Pwdata), .Pstrb(Pstrb),
        .Pready(Pready), .Prdata(Prdata), .Pslverr(Pslverr),
        .Rx(Rx), .Tx(Tx),
        .TxIrq(TxIrq), .RxIrq(RxIrq), .ErrIrq(ErrIrq), .Irq(Irq),
        .TxDmaReq(TxDmaReq), .RxDmaReq(RxDmaReq),
        .DmaTxValid(DmaTxValid), .DmaTxReady(DmaTxReady),
        .DmaTxData(DmaTxData), .DmaRxValid(DmaRxValid),
        .DmaRxReady(DmaRxReady), .DmaRxData(DmaRxData)
    );

    always #5 Pclk = ~Pclk;
    initial Pclk = 1'b0;

    task automatic CheckExpect(input bit Condition, input string Message);
        begin
            Checks = Checks + 1;
            if (!Condition) begin
                Failures = Failures + 1;
                $display("FAIL @%0t: %s", $time, Message);
            end
        end
    endtask

    task automatic ResetDut;
        begin
            Loopback = 1'b0;
            RxDrive = 1'b1;
            Psel = 1'b0;
            Penable = 1'b0;
            Pwrite = 1'b0;
            Paddr = 32'b0;
            Pwdata = 32'b0;
            Pstrb = 4'b0;
            DmaTxValid = 1'b0;
            DmaTxData = 8'h00;
            DmaRxReady = 1'b0;
            ApbResetN = 1'b0;
            repeat (5) @(posedge Pclk);
            ApbResetN = 1'b1;
            repeat (3) @(posedge Pclk);
        end
    endtask

    task automatic ApbWrite(
        input logic    [11:0] Addr,
        input logic    [31:0] Data,
        input logic    [3:0]  Strb,
        output logic          Err,
        output integer        Waits
    );
        logic          [31:0] HeldAddr;
        logic          [31:0] HeldData;
        logic          [3:0]  HeldStrb;
        begin
            Waits = 0;
            HeldAddr = 32'h4000_4000 + {20'b0, Addr};
            HeldData = Data;
            HeldStrb = Strb;
            @(posedge Pclk); #1;
            Psel = 1'b1;
            Penable = 1'b0;
            Pwrite = 1'b1;
            Paddr = HeldAddr;
            Pwdata = Data;
            Pstrb = Strb;
            @(posedge Pclk); #1;
            Penable = 1'b1;
            #1;
            while (!Pready) begin
                CheckExpect(Paddr === HeldAddr, "APB PADDR changed during wait");
                CheckExpect(Pwdata === HeldData, "APB PWDATA changed during wait");
                CheckExpect(Pstrb === HeldStrb, "APB PSTRB changed during wait");
                Waits = Waits + 1;
                ApbWaitCycles = ApbWaitCycles + 1;
                if (Waits > 200000) $fatal(1, "APB write timeout at %03x", Addr);
                @(posedge Pclk); #1;
            end
            @(posedge Pclk); #1;
            Err = Pslverr;
            Psel = 1'b0;
            Penable = 1'b0;
            Pwrite = 1'b0;
            Pstrb = 4'b0;
            ApbTransactions = ApbTransactions + 1;
            if (Waits != 0) ApbWaitTransactions = ApbWaitTransactions + 1;
            @(posedge Pclk); #1;
        end
    endtask

    task automatic ApbRead(
        input logic    [11:0] Addr,
        output logic   [31:0] Data,
        output logic          Err,
        output integer        Waits
    );
        logic          [31:0] HeldAddr;
        begin
            Waits = 0;
            HeldAddr = 32'h4000_4000 + {20'b0, Addr};
            @(posedge Pclk); #1;
            Psel = 1'b1;
            Penable = 1'b0;
            Pwrite = 1'b0;
            Paddr = HeldAddr;
            Pwdata = 32'b0;
            Pstrb = 4'b0;
            @(posedge Pclk); #1;
            Penable = 1'b1;
            #1;
            while (!Pready) begin
                CheckExpect(Paddr === HeldAddr, "APB read PADDR changed during wait");
                Waits = Waits + 1;
                ApbWaitCycles = ApbWaitCycles + 1;
                if (Waits > 200000) $fatal(1, "APB read timeout at %03x", Addr);
                @(posedge Pclk); #1;
            end
            // APB response payload and PSLVERR belong to the access phase;
            // capture them before the handshake edge pops RX DATA.
            Data = Prdata;
            Err = Pslverr;
            @(posedge Pclk); #1;
            Psel = 1'b0;
            Penable = 1'b0;
            ApbTransactions = ApbTransactions + 1;
            @(posedge Pclk); #1;
        end
    endtask

    task automatic WriteOk(input logic [11:0] Addr, input logic [31:0] Data);
        logic                 Err;
        integer               Waits;
        begin
            ApbWrite(Addr, Data, 4'b1111, Err, Waits);
            if (Waits < 0) $fatal(1, "internal APB wait count error");
            CheckExpect(!Err, $sformatf("unexpected APB write error at %03x", Addr));
        end
    endtask

    task automatic ReadOk(input logic [11:0] Addr, output logic [31:0] Data);
        logic                 Err;
        integer               Waits;
        begin
            ApbRead(Addr, Data, Err, Waits);
            if (Waits < 0) $fatal(1, "internal APB read wait count error");
            CheckExpect(!Err, $sformatf("unexpected APB read error at %03x", Addr));
        end
    endtask

    task automatic WaitRxLevel(input integer Wanted);
        logic          [31:0] Level;
        integer               CurrentLevel;
        integer               N;
        begin
            N = 0;
            Level = 0;
            CurrentLevel = int'(Level[15:8]);
            while (CurrentLevel < Wanted) begin
                ReadOk(12'h010, Level);
                CurrentLevel = int'(Level[15:8]);
                N = N + 1;
                if (N > 200) $fatal(1, "RX level timeout wanted %0d, got %0d", Wanted, Level[15:8]);
            end
            CheckExpect(Level[31:16] == 0 && Level[7:0] == 0,
                         "FIFO_LEVEL returned non-level bits");
        end
    endtask

    task automatic ReadDataExpect(input logic [7:0] ExpectedLocal);
        logic          [31:0] Data;
        begin
            ReadOk(12'h000, Data);
            CheckExpect(Data[31:8] == 0, "DATA read returned non-byte bits");
            CheckExpect(Data[7:0] == ExpectedLocal, $sformatf("RX byte %02x expected %02x", Data[7:0], ExpectedLocal));
            RxBytesChecked = RxBytesChecked + 1;
        end
    endtask

    // Drive one byte through the UART's FIFO-level TX sideband.  valid and
    // data stay asserted until the shared FIFO accepts the byte.
    task automatic DmaTxWrite(input logic [7:0] DataIn, output integer Waits);
        begin
            Waits = 0;
            DmaTxData = DataIn;
            DmaTxValid = 1'b1;
            #1;
            while (!DmaTxReady) begin
                @(posedge Pclk); #1;
                Waits = Waits + 1;
                if (Waits > 200000) $fatal(1, "DMA TX timeout for %02x", DataIn);
            end
            @(posedge Pclk); #1;
            DmaTxValid = 1'b0;
            DmaTxData = 8'h00;
        end
    endtask

    // Exercise the RX sideband with a deterministic randomized backpressure
    // length.  The output must remain unchanged until the ready handshake.
    task automatic DmaReadExpect(
        input logic    [7:0]  ExpectedLocal,
        input integer         HoldCycles
    );
        logic          [7:0]  HeldData;
        integer               N;
        begin
            // A ready pulse is the DMA ownership request.  Drop ready after
            // valid is registered to verify that the owner survives stall.
            DmaRxReady = 1'b1;
            #1;
            N = 0;
            while (!DmaRxValid) begin
                @(posedge Pclk); #1;
                N = N + 1;
                if (N > 200000) $fatal(1, "DMA RX timeout for %02x", ExpectedLocal);
            end
            DmaRxReady = 1'b0;
            #1;
            HeldData = DmaRxData;
            CheckExpect(HeldData === ExpectedLocal,
                         $sformatf("DMA RX byte %02x expected %02x", HeldData, ExpectedLocal));
            repeat (HoldCycles) begin
                @(posedge Pclk); #1;
                CheckExpect(DmaRxValid && DmaRxData === HeldData,
                             "DMA RX valid/data changed under backpressure");
            end
            DmaRxReady = 1'b1;
            #1;
            CheckExpect(DmaRxValid && DmaRxData === ExpectedLocal,
                         "DMA RX handshake payload changed");
            @(posedge Pclk); #1;
            DmaRxReady = 1'b0;
        end
    endtask

    // Set up an APB DATA write while a DMA TX byte is waiting.  The APB
    // transfer must win this access phase and DMA must see ready low.
    task automatic ApbTxConflict(
        input logic    [7:0]  ApbData,
        input logic    [7:0]  DmaData
    );
        logic                 Err;
        begin
            @(posedge Pclk); #1;
            Psel = 1'b1;
            Penable = 1'b0;
            Pwrite = 1'b1;
            Paddr = 32'h4000_4000;
            Pwdata = {24'b0, ApbData};
            Pstrb = 4'b1111;
            @(posedge Pclk); #1;
            Penable = 1'b1;
            DmaTxData = DmaData;
            DmaTxValid = 1'b1;
            #1;
            CheckExpect(!DmaTxReady, "DMA TX ready was not suppressed by APB DATA write");
            CheckExpect(Pready, "APB DATA conflict unexpectedly inserted a wait");
            @(posedge Pclk); #1;
            Err = Pslverr;
            CheckExpect(!Err, "APB DATA conflict returned PSLVERR");
            Psel = 1'b0;
            Penable = 1'b0;
            Pwrite = 1'b0;
            Pstrb = 4'b0;
            #1;
            CheckExpect(DmaTxReady, "DMA TX did not become ready after APB ownership ended");
            @(posedge Pclk); #1;
            DmaTxValid = 1'b0;
            DmaTxData = 8'h00;
            @(posedge Pclk); #1;
        end
    endtask

    // Check the FIFO level transition as well as the payload.  This catches
    // duplicate RX pushes caused by a level-sensitive frame-done event.
    task automatic SendFrameOne(
        input logic    [7:0]  DataIn,
        input bit             ParityEnable,
        input bit             ParityOdd,
        input bit             BadParity,
        input bit             BadStop
    );
        logic          [31:0] BeforeLevel;
        logic          [31:0] AfterLevel;
        integer               BeforeCount;
        begin
            ReadOk(12'h010, BeforeLevel);
            BeforeCount = int'(BeforeLevel[15:8]);
            CheckExpect(BeforeLevel[31:16] == 0 && BeforeLevel[7:0] == 0,
                         "FIFO_LEVEL before frame returned non-level bits");
            CheckExpect(BeforeCount < RxFifoDepth, "RX FIFO unexpectedly full before frame");
            SendFrame(DataIn, ParityEnable, ParityOdd, BadParity, BadStop);
            WaitRxLevel(BeforeCount + 1);
            ReadOk(12'h010, AfterLevel);
            CheckExpect(AfterLevel[31:16] == 0 && AfterLevel[7:0] == 0,
                         "FIFO_LEVEL after frame returned non-level bits");
            CheckExpect(int'(AfterLevel[15:8]) == BeforeCount + 1,
                   $sformatf("RX frame did not push exactly one byte (before=%0d after=%0d)",
                             BeforeCount, AfterLevel[15:8]));
            RxPushChecks = RxPushChecks + 1;
            ReadDataExpect(DataIn);
        end
    endtask

    task automatic SendFrame(
        input logic    [7:0]  Data,
        input bit             ParityEnable,
        input bit             ParityOdd,
        input bit             BadParity,
        input bit             BadStop
    );
        logic                 Parity;
        integer               B;
        begin
            Parity = ParityOdd ? ~(^Data) : ^Data;
            if (BadParity) Parity = ~Parity;
            RxDrive = 1'b0;
            repeat (BitCycles) @(posedge Pclk);
            for (B = 0; B < 8; B = B + 1) begin
                RxDrive = Data[B];
                repeat (BitCycles) @(posedge Pclk);
            end
            if (ParityEnable) begin
                RxDrive = Parity;
                repeat (BitCycles) @(posedge Pclk);
            end
            RxDrive = BadStop ? 1'b0 : 1'b1;
            repeat (BitCycles) @(posedge Pclk);
            RxDrive = 1'b1;
            repeat (BitCycles / 2) @(posedge Pclk);
        end
    endtask

    function automatic logic ExpectedTxBit(
        input logic    [7:0]  Data,
        input integer         Index,
        input bit             ParityEnable,
        input bit             ParityOdd
    );
        begin
            if (Index == 0) ExpectedTxBit = 1'b0;
            else if (Index <= 8) ExpectedTxBit = Data[Index-1];
            else if (ParityEnable && Index == 9)
                ExpectedTxBit = ParityOdd ? ~(^Data) : ^Data;
            else ExpectedTxBit = 1'b1;
        end
    endfunction

    task automatic CaptureTxFrame(
        input logic    [7:0]  ExpectedLocal,
        input bit             ParityEnable,
        input bit             ParityOdd
    );
        integer               N;
        integer               IdleCycles;
        logic                 Observed;
        begin
            IdleCycles = 0;
            while (Tx !== 1'b0) begin
                @(posedge Pclk); #1;
                IdleCycles = IdleCycles + 1;
                if (IdleCycles > 2000) $fatal(1, "TX start timeout");
            end
            for (N = 0; N < (ParityEnable ? 11 : 10); N = N + 1) begin
                repeat (BitCycles / 2) @(posedge Pclk);
                #1 Observed = Tx;
                CheckExpect(Observed === ExpectedTxBit(ExpectedLocal, N, ParityEnable, ParityOdd),
                       $sformatf("TX bit %0d mismatch for byte %02x", N, ExpectedLocal));
                BitPeriodChecks = BitPeriodChecks + 1;
                repeat (BitCycles - BitCycles / 2) @(posedge Pclk);
            end
            TxBytesChecked = TxBytesChecked + 1;
        end
    endtask

    task automatic CheckStatusBit(input logic [4:0] BitIndex, input bit ExpectedLocal, input string Name);
        logic          [31:0] Status;
        begin
            ReadOk(12'h004, Status);
            CheckExpect(Status[BitIndex] === ExpectedLocal, $sformatf("STATUS %s mismatch", Name));
        end
    endtask

    initial begin : TestSequence
        logic          [31:0] Data;
        logic                 Err;
        integer               Waits;
        integer               MaxWait;
        integer               DmaArmWaits;

        ResetDut();
        ReadOk(12'h020, Data);
        CheckExpect(Data == 32'h5541_5231, "VERSION mismatch");
        ReadOk(12'h00c, Data);
        CheckExpect(Data[15:0] == 16'd26, "BAUD_DIV reset mismatch");
        ReadOk(12'h014, Data);
        CheckExpect(Data[4:0] == 5'd2 && Data[12:8] == 5'd1, "WATERMARK reset mismatch");

        // Address, access type and strobe checks.
        ApbRead(12'h024, Data, Err, Waits);
        CheckExpect(Err, "invalid APB read did not report PSLVERR");
        ApbWrite(12'h004, 32'h0, 4'b1111, Err, Waits);
        CheckExpect(Err, "write to read-only STATUS did not report PSLVERR");
        ApbWrite(12'h008, 32'h1, 4'b0001, Err, Waits);
        CheckExpect(Err, "partial CONTROL write did not report PSLVERR");
        ApbWrite(12'h000, 32'h0000_005a, 4'b0000, Err, Waits);
        CheckExpect(Err, "DATA write without byte strobe did not report PSLVERR");
        ApbWrite(12'h014, 32'h0000_0000, 4'b1111, Err, Waits);
        CheckExpect(Err, "invalid WATERMARK write did not report PSLVERR");

        // Configure a short, measurable baud and validate all TX parity modes.
        WriteOk(12'h00c, BaudDiv);
        WriteOk(12'h008, 32'h001); // TX only, no parity.
        WriteOk(12'h000, 32'h0000_00a6);
        CaptureTxFrame(8'ha6, 1'b0, 1'b0);
        WriteOk(12'h008, 32'h005); // TX + even parity.
        WriteOk(12'h000, 32'h0000_005a);
        CaptureTxFrame(8'h5a, 1'b1, 1'b0);
        WriteOk(12'h008, 32'h00d); // TX + odd parity.
        WriteOk(12'h000, 32'h0000_00c3);
        CaptureTxFrame(8'hc3, 1'b1, 1'b1);

        // A full TX FIFO must backpressure APB until the serializer pops data.
        ResetDut();
        WriteOk(12'h00c, BaudDiv);
        WriteOk(12'h008, 32'h001);
        WriteOk(12'h01c, 32'h0000_0001);
        CheckExpect(TxDmaReq && TxIrq && Irq, "TX low watermark DMA/IRQ did not assert");
        WriteOk(12'h01c, 32'h0000_0000);
        MaxWait = 0;
        for (I = 0; I < 40; I = I + 1) begin
            ApbWrite(12'h000, 32'h0000_0100 + I, 4'b1111, Err, Waits);
            CheckExpect(!Err, "TX FIFO DATA write unexpectedly errored");
            if (Waits > MaxWait) MaxWait = Waits;
        end
        ReadOk(12'h010, Data);
        ReadOk(12'h004, Data);
        while (!Data[4]) ReadOk(12'h004, Data);
        ApbWrite(12'h000, 32'h0000_0123, 4'b1111, Err, Waits);
        CheckExpect(!Err, "TX full recovery DATA write errored");
        CheckExpect(Waits > 0, "TX full DATA write never inserted APB wait");
        if (Waits > MaxWait) MaxWait = Waits;
        CheckExpect(MaxWait > 0, "TX full DATA burst did not record APB wait");

        // RX valid none/even/odd frames, including serial loopback with no loss.
        ResetDut();
        WriteOk(12'h00c, BaudDiv);
        WriteOk(12'h008, 32'h002); // RX only, no parity.
        SendFrameOne(8'h3c, 1'b0, 1'b0, 1'b0, 1'b0);
        WriteOk(12'h008, 32'h006); // RX + even parity.
        SendFrameOne(8'h96, 1'b1, 1'b0, 1'b0, 1'b0);
        WriteOk(12'h008, 32'h00e); // RX + odd parity.
        SendFrameOne(8'h69, 1'b1, 1'b1, 1'b0, 1'b0);

        ResetDut();
        WriteOk(12'h00c, BaudDiv);
        WriteOk(12'h008, 32'h003); // TX + RX, no parity.
        Loopback = 1'b1;
        for (I = 0; I < 8; I = I + 1) begin
            ByteValue = 32'h40 + I;
            CheckExpect(ByteValue[31:8] == 0, "loopback byte arithmetic overflow");
            LoopByte = ByteValue[7:0];
            WriteOk(12'h000, {24'b0, LoopByte});
            WaitRxLevel(1);
            ReadOk(12'h010, Data);
            CheckExpect(Data[15:8] == 1, "loopback frame pushed more than one byte");
            RxPushChecks = RxPushChecks + 1;
            ReadDataExpect(LoopByte);
        end
        Loopback = 1'b0;

        // RX error frames are still pushed, and sticky status/IRQ are W1C.
        ResetDut();
        WriteOk(12'h00c, BaudDiv);
        WriteOk(12'h008, 32'h006); // RX + even parity.
        SendFrameOne(8'h5a, 1'b1, 1'b0, 1'b1, 1'b0);
        SendFrameOne(8'ha5, 1'b1, 1'b0, 1'b0, 1'b1);
        ErrorFramesChecked = ErrorFramesChecked + 2;
        CheckStatusBit(9, 1'b1, "PARITY_ERROR");
        CheckStatusBit(8, 1'b1, "FRAME_ERROR");
        WriteOk(12'h01c, 32'h0000_0030); // IRQ enable for frame/parity.
        CheckExpect(ErrIrq && Irq, "error IRQ did not assert");
        WriteOk(12'h018, 32'h0000_0030); // W1C sticky errors.
        CheckStatusBit(9, 1'b0, "PARITY_ERROR W1C");
        CheckStatusBit(8, 1'b0, "FRAME_ERROR W1C");
        CheckExpect(!ErrIrq, "error IRQ did not clear after W1C");

        // Underflow, RX overflow and DMA/watermark levels.
        ResetDut();
        WriteOk(12'h00c, BaudDiv);
        WriteOk(12'h014, 32'h0000_0202);
        WriteOk(12'h008, 32'h002);
        WriteOk(12'h01c, 32'h0000_000e); // RX_HIGH, overflow, underflow IRQs.
        CheckExpect(RxDmaReq == 1'b0 && !RxIrq, "empty RX watermark asserted unexpectedly");
        ApbRead(12'h000, Data, Err, Waits);
        CheckExpect(Err && Data[7:0] == 8'h00, "RX empty read did not underflow");
        CheckStatusBit(7, 1'b1, "RX_UNDERFLOW");
        CheckExpect(ErrIrq && Irq, "underflow IRQ did not assert");
        SendFrame(8'h11, 1'b0, 1'b0, 1'b0, 1'b0);
        SendFrame(8'h22, 1'b0, 1'b0, 1'b0, 1'b0);
        WaitRxLevel(2);
        CheckExpect(RxDmaReq && RxIrq, "RX watermark DMA/IRQ did not assert");
        ReadDataExpect(8'h11);
        ReadDataExpect(8'h22);
        // Refill and intentionally overrun the 8-byte RX FIFO.
        for (I = 0; I < RxFifoDepth + 1; I = I + 1) begin
            ByteValue = 32'h80 + I;
            CheckExpect(ByteValue[31:8] == 0, "overflow byte arithmetic overflow");
            OverflowByte = ByteValue[7:0];
            SendFrame(OverflowByte, 1'b0, 1'b0, 1'b0, 1'b0);
        end
        CheckStatusBit(6, 1'b1, "RX_OVERFLOW");
        CheckExpect(RxDmaReq, "RX DMA request did not remain level high");
        WriteOk(12'h018, 32'h0000_000c); // clear underflow and overflow.
        CheckStatusBit(6, 1'b0, "RX_OVERFLOW W1C");
        CheckStatusBit(7, 1'b0, "RX_UNDERFLOW W1C");

        // FIFO-level DMA sidebands share the existing queues.  First fill a
        // TX FIFO with DMA while TX is disabled, then verify full backpressure.
        ResetDut();
        #1;
        for (I = 0; I < TxFifoDepth; I = I + 1) begin
            ByteValue = 32'h60 + I;
            DmaTxWrite(ByteValue[7:0], Waits);
            CheckExpect(Waits == 0, "DMA TX unexpectedly waited before FIFO full");
        end
        DmaTxData = 8'hef;
        DmaTxValid = 1'b1;
        #1;
        CheckExpect(!DmaTxReady, "DMA TX ready asserted while FIFO was full");
        repeat (3) begin
            @(posedge Pclk); #1;
            CheckExpect(!DmaTxReady, "DMA TX ready changed while FIFO remained full");
        end
        DmaTxValid = 1'b0;
        DmaTxData = 8'h00;

        // APB DATA has fixed priority over a simultaneous DMA TX push.  The
        // two bytes are subsequently serialized in APB-then-DMA order.
        ResetDut();
        WriteOk(12'h00c, BaudDiv);
        DmaTxWrite(8'ha1, Waits);
        ApbTxConflict(8'hb2, 8'hc3);
        ReadOk(12'h010, Data);
        CheckExpect(Data[7:0] == 3, "TX FIFO lost APB/DMA conflict byte");
        WriteOk(12'h008, 32'h001);
        CaptureTxFrame(8'ha1, 1'b0, 1'b0);
        CaptureTxFrame(8'hb2, 1'b0, 1'b0);
        CaptureTxFrame(8'hc3, 1'b0, 1'b0);

        // RX DMA valid/data must hold under backpressure, and APB DATA reads
        // must win if they overlap a pending DMA pop.
        ResetDut();
        WriteOk(12'h00c, BaudDiv);
        WriteOk(12'h008, 32'h002);
        CheckExpect(!DmaRxValid, "DMA RX valid asserted on an empty FIFO");
        SendFrame(8'h31, 1'b0, 1'b0, 1'b0, 1'b0);
        DmaReadExpect(8'h31, 4);

        SendFrame(8'h4a, 1'b0, 1'b0, 1'b0, 1'b0);
        // Request DMA ownership, then withdraw ready before the APB access.
        // The pending DMA word must remain valid and block APB until DMA
        // resumes; APB then reads the following FIFO byte.
        DmaRxReady = 1'b1;
        #1;
        DmaArmWaits = 0;
        while (!DmaRxValid) begin
            @(posedge Pclk); #1;
            DmaArmWaits = DmaArmWaits + 1;
            if (DmaArmWaits > 200000) $fatal(1, "DMA RX owner request timeout");
        end
        DmaRxReady = 1'b0;
        #1;
        SendFrame(8'h4b, 1'b0, 1'b0, 1'b0, 1'b0);
        @(posedge Pclk); #1;
        Psel = 1'b1;
        Penable = 1'b0;
        Pwrite = 1'b0;
        Paddr = 32'h4000_4000;
        Pwdata = 32'b0;
        Pstrb = 4'b0;
        @(posedge Pclk); #1;
        Penable = 1'b1;
        #1;
        CheckExpect(!Pready, "APB DATA read stole an owned DMA FIFO word");
        CheckExpect(DmaRxValid && DmaRxData == 8'h4a,
                     "Owned DMA RX payload was not held during APB wait");
        repeat (2) begin
            @(posedge Pclk); #1;
            CheckExpect(!Pready && DmaRxValid && DmaRxData == 8'h4a,
                         "DMA RX owner/payload changed during APB wait");
        end
        DmaRxReady = 1'b1;
        #1;
        CheckExpect(DmaRxValid && DmaRxData == 8'h4a,
                     "DMA RX payload changed before owned handshake");
        @(posedge Pclk); #1;
        CheckExpect(Pready && !DmaRxValid && Prdata[7:0] == 8'h4b,
                     "APB did not proceed to the next RX FIFO byte");
        CheckExpect(!Pslverr, "APB RX read after DMA ownership returned PSLVERR");
        @(posedge Pclk); #1;
        Psel = 1'b0;
        Penable = 1'b0;
        DmaRxReady = 1'b0;
        @(posedge Pclk); #1;

        // Several independent frames use different hold lengths, exercising
        // ready/valid handshakes without creating a second software queue.
        for (I = 0; I < 5; I = I + 1) begin
            ByteValue = 32'h70 + I;
            SendFrame(ByteValue[7:0], 1'b0, 1'b0, 1'b0, 1'b0);
            DmaReadExpect(ByteValue[7:0], (I * 3 + 1) % 6);
        end

        // Mid-frame reset must terminate TX, clear FIFO and all requests.
        ResetDut();
        WriteOk(12'h00c, BaudDiv);
        WriteOk(12'h008, 32'h001);
        WriteOk(12'h01c, 32'h0000_0001);
        WriteOk(12'h000, 32'h0000_00f0);
        repeat (BitCycles / 2) @(posedge Pclk);
        ApbResetN = 1'b0;
        repeat (3) @(posedge Pclk); #1;
        CheckExpect(Tx === 1'b1, "TXD did not return idle during reset");
        ApbResetN = 1'b1;
        repeat (3) @(posedge Pclk);
        ReadOk(12'h010, Data);
        CheckExpect(Data[15:0] == 16'b0, "FIFO not cleared by reset");
        CheckExpect(!Irq && !TxDmaReq && !RxDmaReq, "IRQ/DMA request not reset");

        $display("PASS: checks=%0d APB transactions=%0d wait_cycles=%0d wait_transactions=%0d tx_frames=%0d rx_bytes=%0d error_frames=%0d bit_samples=%0d",
                 Checks, ApbTransactions, ApbWaitCycles, ApbWaitTransactions,
                 TxBytesChecked, RxBytesChecked, ErrorFramesChecked, BitPeriodChecks);
        if (Failures != 0) $fatal(1, "UART TB failed with %0d failures", Failures);
        $finish;
    end
endmodule
