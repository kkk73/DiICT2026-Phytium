`timescale 1ns/1ps
`default_nettype none

module TbDataMemory;
    localparam logic [31:0] Base = 32'h60000000;
    localparam int Bytes = 16384;
    logic Clk = 0, ResetN = 0;
    AxiTypes::RequestT Request;
    AxiTypes::ResponseT Response;
    byte unsigned Expected [0:Bytes-1];
    integer Cycle = 0, Reads = 0, Writes = 0, Overlap = 0;
    always #5 Clk = ~Clk;
    always @(posedge Clk) begin
        Cycle <= Cycle + 1;
        if (ResetN && Request.WValid && Response.WReady && Response.RValid && Request.RReady) Overlap++;
    end

    AxiDataMemory #(.MemBytes(Bytes)) Dut (.*);

    task automatic WriteBurst(
        input logic [31:0] Addr, input int Size, input int Beats,
        input bit Fixed, input logic [31:0] Seed, input logic [1:0] Error = 0
    );
        logic [31:0] Address, Data;
        integer Lane;
        @(negedge Clk);
        Request.WValid = 1;
        Request.WData = Seed;
        Request.WLast = Beats == 1;
        repeat (3) begin
            @(posedge Clk);
            assert (!Response.WReady) else $fatal(1, "W accepted without AW");
        end
        @(negedge Clk);
        Request.AwValid = 1;
        Request.AwAddr = Addr;
        Request.AwSize = 3'(Size);
        Request.AwLen = 8'(Beats - 1);
        Request.AwBurst = Fixed ? 0 : 1;
        do @(posedge Clk); while (!Response.AwReady);
        @(negedge Clk);
        Request.AwValid = 0;
        for (int Index = 0; Index < Beats; Index++) begin
            Data = Seed + 32'(Index);
            Request.WData = Data;
            Request.WLast = Index == Beats - 1;
            do @(posedge Clk); while (!Response.WReady);
            if (Error == 0) begin
                Address = Addr + (Fixed ? 0 : 32'(Index << Size));
                Lane = int'(Address[1:0]);
                for (int ByteIndex = 0; ByteIndex < (1 << Size); ByteIndex++)
                    Expected[int'(Address - Base) + ByteIndex] = 8'(Data >> ((Lane + ByteIndex) * 8));
            end
            Writes++;
            @(negedge Clk);
        end
        Request.WValid = 0;
        repeat (4) @(negedge Clk);
        Request.BReady = 1;
        do @(posedge Clk); while (!Response.BValid);
        assert (Response.BResp == Error) else $fatal(1, "B response mismatch");
        @(negedge Clk);
        Request.BReady = 0;
    endtask

    task automatic ReadBurst(
        input logic [31:0] Addr, input int Size, input int Beats,
        input bit Fixed, input bit Stall, input logic [1:0] Error = 0
    );
        logic [31:0] Address, Value;
        integer PreviousCycle;
        @(negedge Clk);
        Request.ArValid = 1;
        Request.ArAddr = Addr;
        Request.ArSize = 3'(Size);
        Request.ArLen = 8'(Beats - 1);
        Request.ArBurst = Fixed ? 0 : 1;
        do @(posedge Clk); while (!Response.ArReady);
        @(negedge Clk);
        Request.ArValid = 0;
        PreviousCycle = -1;
        for (int Index = 0; Index < Beats; Index++) begin
            Request.RReady = 0;
            if (Stall) repeat (3) @(negedge Clk);
            Request.RReady = 1;
            do @(posedge Clk); while (!Response.RValid);
            Value = 0;
            if (Error == 0) begin
                Address = Addr + (Fixed ? 0 : 32'(Index << Size));
                for (int ByteIndex = 0; ByteIndex < (1 << Size); ByteIndex++)
                    Value |= {24'd0, Expected[int'(Address - Base) + ByteIndex]} << (ByteIndex * 8);
            end
            assert (Response.RData == Value && Response.RResp == Error && Response.RLast == (Index == Beats - 1))
                else $fatal(1, "R mismatch beat=%0d data=%h expected=%h resp=%0d", Index, Response.RData, Value, Response.RResp);
            if (!Stall && PreviousCycle >= 0)
                assert (Cycle == PreviousCycle + 1) else $fatal(1, "BRAM read inserted a bubble");
            PreviousCycle = Cycle;
            Reads++;
            @(negedge Clk);
        end
        Request.RReady = 0;
        if (!Stall && Beats == 256)
            $display("BRAM_STREAM PASS beats=256 payload_cycles=256 bytes_per_cycle=4");
    endtask

    assert property (@(posedge Clk) disable iff (!ResetN)
        Response.RValid && !Request.RReady |=> Response.RValid && $stable({Response.RData, Response.RResp, Response.RLast}));
    assert property (@(posedge Clk) disable iff (!ResetN)
        Response.BValid && !Request.BReady |=> Response.BValid && $stable(Response.BResp));

    initial begin
        Request = '0;
        repeat (8) @(negedge Clk);
        ResetN = 1;
        WriteBurst(Base, 2, 256, 0, 32'h12340000);
        ReadBurst(Base, 2, 256, 0, 0);
        WriteBurst(Base + 5, 0, 1, 0, 32'h0000ab00);
        WriteBurst(Base + 6, 1, 1, 0, 32'h76540000);
        ReadBurst(Base + 4, 2, 1, 0, 1);
        ReadBurst(Base + 5, 0, 1, 0, 1);
        ReadBurst(Base + 6, 1, 1, 0, 1);
        WriteBurst(Base + 128, 2, 16, 1, 32'h45670000);
        ReadBurst(Base + 128, 2, 16, 1, 1);
        fork
            WriteBurst(Base + 2048, 2, 64, 0, 32'habcdef00);
            ReadBurst(Base, 2, 64, 0, 0);
        join
        ReadBurst(Base + 2048, 2, 64, 0, 1);
        WriteBurst(Base + Bytes - 4, 2, 1, 0, 32'h76543210);
        ReadBurst(Base + Bytes - 4, 2, 1, 0, 0);
        WriteBurst(Base + 4092, 2, 2, 0, 32'hdeadbeef, 2'b10);
        ReadBurst(Base + 4092, 2, 2, 0, 1, 2'b10);
        ReadBurst(Base + Bytes, 2, 3, 0, 1, 2'b11);
        ReadBurst(Base + 1, 1, 2, 0, 1, 2'b10);
        // 全局复位取消未接收的 R 响应，RAM 内容保留。
        @(negedge Clk);
        Request.ArValid = 1; Request.ArAddr = Base; Request.ArSize = 2; Request.ArLen = 3; Request.ArBurst = 1;
        do @(posedge Clk); while (!Response.ArReady);
        @(negedge Clk); Request.ArValid = 0;
        repeat (6) @(negedge Clk);
        ResetN = 0; Request = '0;
        repeat (8) @(negedge Clk);
        ResetN = 1;
        ReadBurst(Base, 2, 4, 0, 0);
        assert (Overlap > 0) else $fatal(1, "Read/write did not overlap");
        $display("BRAM_MEMORY PASS reads=%0d writes=%0d concurrent_rw=1 reset_recovery=1", Reads, Writes);
        $finish;
    end
endmodule

`default_nettype wire
