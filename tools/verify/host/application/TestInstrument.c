#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "Instrument.h"
#include "FirConfig.h"
#include "AppDriver.h"

static uint32_t Control, Writes, AdcError, Clears;
uint32_t TestFrame, TestChannel;
int32_t TestExpected, TestActual;
uint32_t AppRead(uint32_t Offset)
{
    switch (Offset) {
    case AppId: return 0x41505031;
    case AppStatus: return 17u | (AdcError != 0 ? 8u : 0u);
    case AppControl: return Control;
    case AppAdcError: return AdcError;
    case AppClockHz: return 72000000;
    case AppPeriod: return 360;
    default: return 0;
    }
}
void AppWrite(uint32_t Offset, uint32_t Value)
{
    Writes++;
    if (Offset == AppControl) Control = Value;
    if (Offset == AppCommand && Value == 2) { AdcError = 0; Clears++; }
}
int AppWaitIdle(uint32_t Limit) { return Limit != 0; }
int AppLoadChannel(uint32_t Channel, uint32_t Segments, const int16_t *Coefficients)
{ (void)Channel; (void)Segments; (void)Coefficients; Writes++; return 1; }
int AppSetNetwork(uint32_t Ip, uint32_t High, uint32_t Low, uint32_t Port)
{ (void)Ip; (void)High; (void)Low; (void)Port; return 1; }
int TestRam(void) { return 1; }
int TestDma(void) { return 1; }
int TestFir(uint32_t Count) { return Count >= 16 && Count <= 256; }
static uint32_t Requests;
static void Check(const char *Command, const char *Expected)
{
    char Line[CommandCapacity + 1];
    snprintf(Line, sizeof(Line), "@%u %s", ++Requests, Command);
    const char *Result = InstrumentExecute(Line);
    if (!strstr(Result, Expected)) { fprintf(stderr, "%s -> %s expected %s\n", Command, Result, Expected); assert(0); }
}
int main(void)
{
    assert(InstrumentInit());
    assert(ConfigurationVersion == 1 && Control == 0);
    Check("*IDN?", "OK DIICT,APP1");
    Check("*IDN? 1", "ERR -109");
    Check("FIR:COEF 0,0,32767", "ERR -221");
    Check("CONF:BEGIN", "OK");
    Check("FIR:SEGM 4,8", "ERR -222");
    Check("FIR:SEGM 0,16", "OK");
    Check("CONF:COMMIT", "ERR -221");
    assert(ConfigurationVersion == 1 && ActiveConfiguration.Channels[0].Segments == 31);
    Check("FIR:AVG 0", "OK");
    Check("FIR:COEF 0,0,32768", "ERR -222");
    Check("FIR:COEF 0,0,-32768", "OK");
    Check("CONF:COMMIT", "OK 2");
    assert(ActiveConfiguration.Channels[0].Coefficients[0] == -32768);
    Check("FIR:COEF? 0,0,1", "OK -32768");
    Check("ACQ:START", "OK");
    uint32_t StartedWrites = Writes;
    Check("ACQ:START", "OK");
    assert(Writes == StartedWrites);
    AdcError = 4;
    uint32_t BeforeClear = Clears;
    assert(FirService() && AdcError == 0 && Control == 1);
    assert(Clears == BeforeClear + 1 && AdcRecoveries == 1);
    Check("ADC:STAT?", "OK 0,4,1");
    AdcError = 1;
    StartedWrites = Writes;
    assert(!FirService() && Writes == StartedWrites);
    Check("ACQ:START", "OK");
    assert(AdcError == 0 && AdcRecoveries == 2);
    Check("ADC:STAT?", "OK 0,1,2");
    for (uint32_t Retry = 0; Retry < 4; Retry++) {
        AdcError = 4;
        assert(FirService() && Control == 1 && AdcError == 0);
    }
    Check("ADC:STAT?", "OK 0,4,6");
    ConfigurationPending = 1;
    AdcError = 4;
    StartedWrites = Writes;
    assert(!FirService() && Writes == StartedWrites);
    ConfigurationPending = 0;
    assert(FirService() && AdcRecoveries == 7);
    Check("CONF:BEGIN", "ERR -221");
    Check("TEST:FIR? 16", "ERR -221");
    Check("ACQ:STOP", "OK");
    AdcError = 4;
    StartedWrites = Writes;
    assert(!FirService() && Writes == StartedWrites);
    Check("ACQ:START", "OK");
    Check("ACQ:STOP", "OK");
    Check("TEST:FIR? 15", "ERR -222");
    Check("*TST? 16", "0,PASS");
    Check("FIR:CONF? -1", "ERR -222");
    Check("FIR:CONF? 99999999999999", "ERR -109");
    Check("FIR:CONF? 2147483648", "ERR -109");
    Check("FIR:CONF? -2147483648", "ERR -222");
    Check("CONF:BEGIN;ACQ:START", "ERR -113");
    Check("*RST", "OK 3");
    uint32_t PreviousWrites = Writes;
    char Duplicate[64]; snprintf(Duplicate, sizeof(Duplicate), "@%u *RST", Requests);
    assert(strstr(InstrumentExecute(Duplicate), "OK 3"));
    assert(Writes == PreviousWrites && ConfigurationVersion == 3);
    snprintf(Duplicate, sizeof(Duplicate), "@%u ACQ:START", Requests);
    assert(strstr(InstrumentExecute(Duplicate), "ERR 1001"));
    assert(Control == 0);
    snprintf(Duplicate, sizeof(Duplicate), "@%u *RST", Requests - 1);
    assert(strstr(InstrumentExecute(Duplicate), "ERR 1001"));
    char Sequence[] = "@0 SYST:SEQ?";
    assert(strstr(InstrumentExecute(Sequence), "@0 OK"));
    Check("*CLS", "OK");
    Check("SYST:ERR?", "0,\"No error\"");
    for (int Index = 0; Index < 12; Index++) Check("BAD?", "ERR -113");
    for (int Index = 0; Index < 7; Index++) Check("SYST:ERR?", "-113,");
    Check("SYST:ERR?", "-350,");
    Check("SYST:ERR?", "0,\"No error\"");
    uint32_t Random = 1234567;
    for (int Index = 0; Index < 20000; Index++) {
        Random = Random * 1664525u + 1013904223u;
        uint32_t Numerator = Random;
        Random = Random * 1664525u + 1013904223u;
        uint32_t Denominator = Random | 1u;
        assert(DivideUnsigned(Numerator, Denominator) == Numerator / Denominator);
    }
    puts("PASS INSTRUMENT parser/staging/readback/retry/errors/division");
    return 0;
}
