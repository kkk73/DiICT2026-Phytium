#include "Instrument.h"
#include "FirConfig.h"
#include "SelfTest.h"
#include "AppDriver.h"

static ReplyText Reply, Cached;
static uint32_t LastId;
static char LastRequest[CommandCapacity + 1];
static int HaveRequest;
static int Errors[8];
static uint32_t ErrorHead, ErrorCount;
uint32_t InstrumentCommands;

static void QueueError(int Code)
{
    if (ErrorCount < 8) { Errors[(ErrorHead + ErrorCount) & 7u] = Code; ErrorCount++; }
    else Errors[(ErrorHead + 7u) & 7u] = -350;
}
static const char *ErrorName(int Code)
{
    switch (Code) {
    case 0: return "No error";
    case -113: return "Undefined header";
    case -109: return "Missing or invalid parameters";
    case -222: return "Data out of range";
    case -221: return "Settings conflict; stop and drain first";
    case -350: return "Queue overflow";
    case 1001: return "Request sequence or reuse error";
    default: return "Execution error";
    }
}
static void ErrorReply(int Code)
{
    QueueError(Code);
    TextAdd(&Reply, "ERR "); TextSigned(&Reply, Code); TextAdd(&Reply, ",\"");
    TextAdd(&Reply, ErrorName(Code)); TextAdd(&Reply, "\"");
}
static void Field(uint32_t Value) { TextUnsigned(&Reply, Value); TextAdd(&Reply, ","); }
static int NoArguments(int Count) { return Count == 0; }

int InstrumentInit(void)
{
    HaveRequest = 0; ErrorHead = 0; ErrorCount = 0;
    InstrumentCommands = 0;
    AdcLastError = 0; AdcRecoveries = 0;
    return AppRead(AppId) == 0x41505031u && FirDefaults();
}
static int Execute(const char *Header, const char *Arguments)
{
    int32_t Values[18];
    int Count = ReadValues(Arguments, Values, 18);
    if (TextEqual(Header, "*IDN?")) {
        if (!NoArguments(Count)) return -109;
        TextAdd(&Reply, "DIICT,APP1,XC7A100T,2.1");
    } else if (TextEqual(Header, "SYST:VERS?")) {
        if (Count) return -109;
        TextAdd(&Reply, "2,SCPI-STYLE,UDP8081,MAX192,CPU72000000,ADC8X200000,TAPS82/40,SD,PERF-OFF,ADC-REARM");
    } else if (TextEqual(Header, "ADC:STAT?")) {
        if (Count) return -109;
        Field(AppRead(AppAdcError)); Field(AdcLastError); TextUnsigned(&Reply, AdcRecoveries);
    } else if (TextEqual(Header, "SYST:STAT?")) {
        if (Count) return -109;
        Field(AppRead(AppControl)); Field(AppRead(AppStatus)); Field(AppRead(AppAdcError));
        Field(ConfigurationVersion); Field((uint32_t)ConfigurationPending);
        Field(AppRead(AppLastFrame)); TextUnsigned(&Reply, AppRead(AppSent));
    } else if (TextEqual(Header, "SYST:ERR?")) {
        if (Count) return -109;
        int Error = 0;
        if (ErrorCount) { Error = Errors[ErrorHead]; ErrorHead = (ErrorHead + 1u) & 7u; ErrorCount--; }
        TextSigned(&Reply, Error); TextAdd(&Reply, ",\""); TextAdd(&Reply, ErrorName(Error)); TextAdd(&Reply, "\"");
    } else if (TextEqual(Header, "*CLS")) {
        if (Count) return -109;
        ErrorHead = 0; ErrorCount = 0;
    } else if (TextEqual(Header, "ACQ:STOP")) {
        if (Count) return -109;
        if (!FirStop()) return -200;
    } else if (TextEqual(Header, "ACQ:START")) {
        if (Count) return -109;
        if (!FirStart(0)) return -221;
    } else if (TextEqual(Header, "ACQ:PER?")) {
        if (Count) return -109;
        Field(AppRead(AppPeriod)); TextUnsigned(&Reply, AppRead(AppClockHz));
    } else if (TextEqual(Header, "CONF:BEGIN")) {
        if (Count) return -109;
        if (!FirStopped() || ConfigurationPending) return -221;
        FirBegin();
    } else if (TextEqual(Header, "CONF:ABORT")) {
        if (Count) return -109;
        ConfigurationPending = 0;
    } else if (TextEqual(Header, "CONF:COMMIT")) {
        if (Count) return -109;
        if (!FirCommit()) return -221;
        TextUnsigned(&Reply, ConfigurationVersion);
    } else if (TextEqual(Header, "FIR:SEGM")) {
        if (Count != 2) return -109;
        if (!ConfigurationPending) return -221;
        if (!FirSetSegments((uint32_t)Values[0], (uint32_t)Values[1])) return -222;
    } else if (TextEqual(Header, "FIR:COEF")) {
        if (Count < 3) return -109;
        if (!ConfigurationPending) return -221;
        if (!FirSetCoefficients((uint32_t)Values[0], (uint32_t)Values[1], Values + 2, (uint32_t)Count - 2)) return -222;
    } else if (TextEqual(Header, "FIR:COEF?")) {
        if (Count != 3) return -109;
        uint32_t Channel = (uint32_t)Values[0], Offset = (uint32_t)Values[1], Length = (uint32_t)Values[2];
        if (Channel >= 8 || !Length || Length > 16 || Offset >= 82 || Offset + Length > FirLength(ActiveConfiguration.Channels[Channel].Segments)) return -222;
        for (uint32_t Index = 0; Index < Length; Index++) {
            if (Index) TextAdd(&Reply, ",");
            TextSigned(&Reply, ActiveConfiguration.Channels[Channel].Coefficients[Offset + Index]);
        }
    } else if (TextEqual(Header, "FIR:CONF?")) {
        if (Count != 1) return -109;
        uint32_t Channel = (uint32_t)Values[0];
        if (Channel >= 8) return -222;
        const FirChannel *Selected = &ActiveConfiguration.Channels[Channel];
        Field(Channel); Field(Selected->Enabled); Field(Selected->Segments);
        TextUnsigned(&Reply, FirLength(Selected->Segments));
    } else if (TextEqual(Header, "FIR:AVG") || TextEqual(Header, "FIR:IMP")) {
        if (Count != 1) return -109;
        if (!ConfigurationPending) return -221;
        if (!FirPreset((uint32_t)Values[0], TextEqual(Header, "FIR:IMP"))) return -222;
    } else if (TextEqual(Header, "FIR:CLEAR")) {
        if (Count != 1) return -109;
        if (!FirClear((uint32_t)Values[0])) return -221;
    } else if (TextEqual(Header, "SYST:CLEAR")) {
        if (Count) return -109;
        if (!FirStopped()) return -221;
        AppWrite(AppCommand, 2);
        if (!AppWaitIdle(100000u)) return -200;
        AppWrite(AppIrqStatus, 3);
    } else if (TextEqual(Header, "*RST")) {
        if (Count) return -109;
        if (!FirDefaults()) return -200;
        TextUnsigned(&Reply, ConfigurationVersion);
    } else if (TextEqual(Header, "TEST:RAM?") || TextEqual(Header, "TEST:DMA?") ||
               TextEqual(Header, "TEST:FIR?") || TextEqual(Header, "*TST?")) {
        int Fir = TextEqual(Header, "TEST:FIR?") || TextEqual(Header, "*TST?");
        if (Count > (Fir ? 1 : 0) || Count < 0) return -109;
        if (!FirStopped() || ConfigurationPending) return -221;
        uint32_t Frames = Count == 1 ? (uint32_t)Values[0] : 96u;
        if (Fir && (Frames < 16 || Frames > 256)) return -222;
        int Passed;
        if (TextEqual(Header, "TEST:RAM?")) Passed = TestRam();
        else if (TextEqual(Header, "TEST:DMA?")) Passed = TestDma();
        else {
            if (TextEqual(Header, "*TST?") && (!TestRam() || !TestDma())) return -200;
            Passed = TestFir(Frames);
            if (!Passed) {
                TextAdd(&Reply, "FAIL,"); Field(TestFrame); Field(TestChannel);
                TextSigned(&Reply, TestExpected); TextAdd(&Reply, ","); TextSigned(&Reply, TestActual);
                QueueError(-200);
                return 0;
            }
        }
        if (!Passed) return -200;
        TextAdd(&Reply, "0,PASS");
    } else if (TextEqual(Header, "*OPC?")) {
        if (Count) return -109;
        TextAdd(&Reply, "1");
    } else return -113;
    return 0;
}
const char *InstrumentExecute(char *Line)
{
    TextReset(&Reply);
    /* 请求号为正int32，单个控制端严格递增；只缓存最近一条应答。 */
    const char *Position = Line;
    int32_t ParsedId;
    if (TextEqual(Line, "@0 SYST:SEQ?")) {
        TextAdd(&Reply, "@0 OK "); TextUnsigned(&Reply, HaveRequest ? LastId : 0); TextAdd(&Reply, "\n");
        return Reply.Data;
    }
    if (*Position++ != '@' || !ReadInteger(&Position, &ParsedId) || ParsedId < 1 || *Position++ != ' ') {
        TextAdd(&Reply, "@0 "); ErrorReply(-109); TextAdd(&Reply, "\n"); return Reply.Data;
    }
    while (*Position == ' ') Position++;
    uint32_t Id = (uint32_t)ParsedId;
    const char *Previous = LastRequest, *Current = Position;
    while (*Previous && *Previous == *Current) { Previous++; Current++; }
    if (HaveRequest && Id == LastId && *Previous == *Current) return Cached.Data;
    TextAdd(&Reply, "@"); TextUnsigned(&Reply, Id); TextAdd(&Reply, " ");
    if (HaveRequest && Id <= LastId) { ErrorReply(1001); TextAdd(&Reply, "\n"); return Reply.Data; }
    uint32_t Length = 0;
    while (Position[Length] && Length < CommandCapacity) { LastRequest[Length] = Position[Length]; Length++; }
    LastRequest[Length] = 0;
    char *Header = (char *)Position;
    char *Arguments = Header;
    while (*Arguments && *Arguments != ' ') Arguments++;
    if (*Arguments) *Arguments++ = 0;
    TextAdd(&Reply, "OK ");
    uint32_t Body = Reply.Used;
    int Error = Execute(Header, Arguments);
    if (Error) { Reply.Used = Body - 3; Reply.Data[Reply.Used] = 0; ErrorReply(Error); }
    TextAdd(&Reply, "\n");
    LastId = Id; HaveRequest = 1; InstrumentCommands++;
    Cached.Used = Reply.Used;
    for (uint32_t Index = 0; Index <= Reply.Used; Index++) Cached.Data[Index] = Reply.Data[Index];
    return Reply.Data;
}
