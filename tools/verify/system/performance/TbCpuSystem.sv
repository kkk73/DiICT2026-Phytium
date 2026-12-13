/* verilator lint_off PINCONNECTEMPTY */
`timescale 1ns/1ps
`default_nettype none
module TbCpuSystem #(parameter bit SplitClock = 1'b0);
    // TX FIFO depth is intentionally reduced for the low-area configuration;
    // the smoke image's boot/SRAM banners are therefore serialized before it
    // publishes the mailbox marker.
    localparam int SmokeTimeoutCycles = 100000;
    logic          ACLK, ARESETn;
    logic          CpuResetN = 1'b1;
    logic          RestartChecked = 1'b0;
    logic   [31:0] MailboxValue;
    logic          Lockup, BusError, UartTxPin;
    logic          MemoryAwValid, MemoryAwReady; logic [31:0] MemoryAwAddr;
    logic   [2:0]  MemoryAwSize; logic [1:0] MemoryAwBurst; logic [7:0] MemoryAwLen;
    logic          MemoryWValid, MemoryWReady; logic [31:0] MemoryWData; logic MemoryWLast;
    logic          MemoryBValid, MemoryBReady; logic [1:0] MemoryBResp;
    logic          MemoryArValid, MemoryArReady; logic [31:0] MemoryArAddr;
    logic   [2:0]  MemoryArSize; logic [1:0] MemoryArBurst; logic [7:0] MemoryArLen;
    logic          MemoryRValid, MemoryRReady; logic [31:0] MemoryRData; logic [1:0] MemoryRResp; logic MemoryRLast;
    logic DataClock = 1'b0;
    always #5 DataClock = ~DataClock;
    always #(SplitClock ? 6.944 : 5.000) ACLK = ~ACLK;
    wire PeripheralClock = SplitClock ? DataClock : ACLK;
    CpuSystem #(.SplitClock(SplitClock)) Dut (
        .WideRequest(), .WideResponse('0),
        .DataClk(PeripheralClock), .DataResetN(ARESETn),
                        .ACLK, .ARESETn,
                        .CpuResetN(CpuResetN), .UartRxPin(1'b1),
                           .DebugMailbox(MailboxValue),
                           .DebugLockup(Lockup), .DebugBusError(BusError),
                           .UartTxPin(UartTxPin), .MemoryAwValid(MemoryAwValid), .MemoryAwReady(MemoryAwReady),
                           .MemoryAwAddr(MemoryAwAddr), .MemoryAwSize(MemoryAwSize), .MemoryAwBurst(MemoryAwBurst), .MemoryAwLen(MemoryAwLen),
                           .MemoryWValid(MemoryWValid), .MemoryWReady(MemoryWReady), .MemoryWData(MemoryWData), .MemoryWLast(MemoryWLast),
                           .MemoryBValid(MemoryBValid), .MemoryBReady(MemoryBReady), .MemoryBResp(MemoryBResp),
                           .MemoryArValid(MemoryArValid), .MemoryArReady(MemoryArReady), .MemoryArAddr(MemoryArAddr),
                           .MemoryArSize(MemoryArSize), .MemoryArBurst(MemoryArBurst), .MemoryArLen(MemoryArLen),
                           .MemoryRValid(MemoryRValid), .MemoryRReady(MemoryRReady), .MemoryRData(MemoryRData), .MemoryRResp(MemoryRResp), .MemoryRLast(MemoryRLast));
    assign MemoryAwReady=1'b0; assign MemoryWReady=1'b0; assign MemoryBValid=1'b0; assign MemoryBResp=2'b11;
    assign MemoryArReady=1'b0; assign MemoryRValid=1'b0; assign MemoryRData=32'd0; assign MemoryRResp=2'b11; assign MemoryRLast=1'b1;
    if (SplitClock) begin : GRestart
        initial begin
            wait (ARESETn);
            // UART 状态读已在 CPU 侧握手，但还未收到跨域响应时按 KEY1。
            do @(posedge ACLK);
            while (!(Dut.ArValid && Dut.ArReady && Dut.ArAddr[31:16] == 16'h4000));
            #1;
            force Dut.USoc.UApbBridge.Pready = 1'b0;
            CpuResetN = 1'b0;
            repeat (2) @(negedge ACLK);
            CpuResetN = 1'b1;
            repeat (80) @(negedge ACLK);
            assert (!Dut.CoreResetN) else $fatal(1, "CPU left reset before the old bus response completed");
            release Dut.USoc.UApbBridge.Pready;
            RestartChecked = 1'b1;
        end
    end

    integer        Cycles;
    integer        ReadTransactions;
    integer        WriteTransactions;
    always @(posedge ACLK) begin
        if (Dut.ArValid && Dut.ArReady)
            ReadTransactions <= ReadTransactions + 1;
        if (Dut.AwValid && Dut.AwReady)
            WriteTransactions <= WriteTransactions + 1;
    end
    initial begin
        bit            Passed;
        ACLK = 1'b0;
        ARESETn = 1'b0;
        ReadTransactions = 0;
        WriteTransactions = 0;
        Passed = 1'b0;
        repeat (8) @(posedge ACLK);
        @(negedge ACLK);
        ARESETn = 1'b1;
        for (Cycles = 0; Cycles < SmokeTimeoutCycles; Cycles = Cycles + 1) begin
            @(posedge ACLK);
            if (MailboxValue === 32'h534d4f4b && (!SplitClock || RestartChecked)) begin
                $display("[PASS] Cortex-M0 smoke mailbox=0x%08x cycles=%0d reads=%0d writes=%0d",
                         MailboxValue, Cycles, ReadTransactions, WriteTransactions);
                if (SplitClock) $display("CPU_RESTART PASS outstanding_peripheral_read=1 extended_stall_cycles=80");
                Passed = 1'b1;
                break;
            end
            if (Lockup === 1'b1) begin
                $fatal(1, "Cortex-M0 entered LOCKUP at cycle %0d", Cycles);
            end
            if (BusError === 1'b1) begin
                $fatal(1, "Cortex-M0 observed AXI error at cycle %0d", Cycles);
            end
        end
        if (!Passed)
            $fatal(1, "Cortex-M0 smoke timeout mailbox=0x%08x reads=%0d writes=%0d",
                   MailboxValue, ReadTransactions, WriteTransactions);
        $finish;
    end
endmodule
`default_nettype wire
