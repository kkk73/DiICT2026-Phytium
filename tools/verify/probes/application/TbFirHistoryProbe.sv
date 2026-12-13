`timescale 1ns/1ps
`default_nettype none

module TbFirHistoryProbe;
    logic                  Clk;
    logic [4:0]            ReadEnable = 0, WriteEnable = 0;
    logic [2:0]            ReadContext = 0, WriteContext = 0;
    logic [639:0]          WriteData [0:4];
    wire  [639:0]          LutData [0:4], BramData [0:4];
    logic [639:0]          Model [0:4][0:7], Expected [0:4];
    logic [31:0]           RandomState = 32'h67c8a901;
    int                    Checked = 0;

    always #5 Clk = !Clk;
    FirHistoryProbe #(.UseBram(1'b0)) ULut (
        .Clk          (Clk),
        .ReadEnable   (ReadEnable),
        .WriteEnable  (WriteEnable),
        .ReadContext  (ReadContext),
        .WriteContext (WriteContext),
        .WriteData    (WriteData),
        .ReadData     (LutData)
    );
    FirHistoryProbe #(.UseBram(1'b1)) UBram (
        .Clk          (Clk),
        .ReadEnable   (ReadEnable),
        .WriteEnable  (WriteEnable),
        .ReadContext  (ReadContext),
        .WriteContext (WriteContext),
        .WriteData    (WriteData),
        .ReadData     (BramData)
    );

    function automatic logic [31:0] NextRandom(input logic [31:0] Value);
        logic [31:0] Step;
        Step = Value ^ (Value << 13);
        Step = Step ^ (Step >> 17);
        NextRandom = Step ^ (Step << 5);
    endfunction

    task automatic Step;
        int Taps;
        logic [2:0] ReadIndex, WriteIndex;
        @(posedge Clk);
        for (int Segment = 0; Segment < 5; Segment++) begin
            Taps = Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 1;
            ReadIndex = Segment < 3 ? ReadContext : {1'b0, ReadContext[1:0]};
            WriteIndex = Segment < 3 ? WriteContext : {1'b0, WriteContext[1:0]};
            if (ReadEnable[Segment])
                Expected[Segment] = Model[Segment][ReadIndex];
            if (WriteEnable[Segment]) begin
                Model[Segment][WriteIndex] = '0;
                for (int BitIndex = 0; BitIndex < 16*Taps; BitIndex++)
                    Model[Segment][WriteIndex][BitIndex] = WriteData[Segment][BitIndex];
            end
        end
        #1;
        for (int Segment = 0; Segment < 5; Segment++) begin
            // Outputs become meaningful after their first enabled read.
            if (Checked > 0 || ReadEnable[Segment]) begin
                if (LutData[Segment] !== Expected[Segment] || BramData[Segment] !== Expected[Segment])
                    $fatal(1, "history storage mismatch segment=%0d check=%0d", Segment, Checked);
            end
        end
        if (&ReadEnable)
            Checked++;
    endtask

    initial begin
        Clk = 0;
        for (int Segment = 0; Segment < 5; Segment++) begin
            WriteData[Segment] = '0;
            Expected[Segment] = '0;
            for (int Channel = 0; Channel < 8; Channel++)
                Model[Segment][Channel] = '0;
        end
        // Initialize physical data without requiring a resettable RAM.
        for (int Channel = 0; Channel < 8; Channel++) begin
            @(negedge Clk);
            WriteEnable = '1;
            WriteContext = 3'(Channel);
            Step();
        end
        @(negedge Clk);
        WriteEnable = '0;
        ReadEnable = '1;
        Step();
        for (int Trial = 0; Trial < 2048; Trial++) begin
            @(negedge Clk);
            RandomState = NextRandom(RandomState);
            ReadContext = RandomState[2:0];
            WriteContext = Trial%3 == 0 ? ReadContext : RandomState[5:3];
            ReadEnable = Trial%5 == 0 ? RandomState[10:6] : 5'b11111;
            WriteEnable = RandomState[15:11];
            for (int Segment = 0; Segment < 5; Segment++) begin
                for (int Word = 0; Word < 20; Word++) begin
                    RandomState = NextRandom(RandomState);
                    WriteData[Segment][32*Word+:32] = RandomState;
                end
            end
            Step();
        end
        $display("PASS FIR_HISTORY_PROBE 2048 randomized cycles, full-width data, contexts, enables and RTL read-before-write semantics");
        $finish;
    end
endmodule

`default_nettype wire
