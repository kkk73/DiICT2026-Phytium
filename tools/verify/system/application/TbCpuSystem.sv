`timescale 1ns/1ps
`default_nettype none
module TbCpuSystem;
    // TX FIFO depth is intentionally reduced for the low-area configuration;
    // the smoke image's boot/SRAM banners are therefore serialized before it
    // publishes the mailbox marker.
    localparam int SmokeTimeoutCycles = 100000;
    logic          ACLK, ARESETn;
    logic   [31:0] MailboxValue;
    logic          Lockup, BusError, UartTxPin;
    always #5 ACLK = ~ACLK;
    CpuSystem Dut (
        /* verilator lint_off PINCONNECTEMPTY */
        .SdClk(), .SdCsN(), .SdMosi(), .SdMiso(1'b1),
        /* verilator lint_on PINCONNECTEMPTY */
                        .ACLK, .ARESETn,
        .RxClk(1'b0), .RxResetN(1'b0), .RxValid(1'b0), .RxError(1'b0), .RxData(8'd0),
                        .CpuResetN(1'b1), .NetClk(ACLK), .NetResetN(ARESETn),
        .AdcData(16'd0), .AdcBusy(1'b0), .AdcFirst(1'b0),
        .AdcCsN(), .AdcReadN(), .AdcConvst(), .AdcReset(), .NetTxValid(), .NetTxData(),
        .UartRxPin(1'b1),
                           .DebugMailbox(MailboxValue),
                           .DebugLockup(Lockup), .DebugBusError(BusError),
                           .UartTxPin(UartTxPin)
    );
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
            if (MailboxValue === 32'h534d4f4b) begin
                $display("[PASS] Cortex-M0 smoke mailbox=0x%08x cycles=%0d reads=%0d writes=%0d",
                         MailboxValue, Cycles, ReadTransactions, WriteTransactions);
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
