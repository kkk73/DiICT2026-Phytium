#include "FirConfig.h"
#include "AppDriver.h"
#include "CommandText.h"
FirConfiguration ActiveConfiguration, StagedConfiguration;
uint32_t ConfigurationVersion;
int ConfigurationPending;
uint32_t AdcLastError, AdcRecoveries;
static int HardwareUncertain;
uint32_t FirLength(uint32_t Segments)
{
    static const uint8_t Lengths[5] = {10, 10, 20, 40, 2};
    uint32_t Length = 0;
    for (uint32_t Index = 0; Index < 5; Index++) if (Segments & (1u << Index)) Length += Lengths[Index];
    return Length;
}
int FirStopped(void) { return (AppRead(AppControl) & 1u) == 0 && AppWaitIdle(200000u); }
int FirStop(void)
{
    AppWrite(AppControl, AppRead(AppControl) & 2u);
    return AppWaitIdle(200000u);
}
static void CopyConfiguration(FirConfiguration *To, const FirConfiguration *From)
{
    /* 逐字段复制，避免裸机链接依赖memcpy。 */
    for (uint32_t Channel = 0; Channel < 8; Channel++) {
        To->Channels[Channel].Segments = From->Channels[Channel].Segments;
        To->Channels[Channel].Enabled = From->Channels[Channel].Enabled;
        for (uint32_t Index = 0; Index < 82; Index++) To->Channels[Channel].Coefficients[Index] = From->Channels[Channel].Coefficients[Index];
        for (uint32_t Index = 0; Index < 3; Index++) To->Channels[Channel].Written[Index] = From->Channels[Channel].Written[Index];
    }
}
int FirClear(uint32_t Mask)
{
    if (!FirStopped() || Mask > 255u) return 0;
    for (uint32_t Channel = 0; Channel < 8; Channel++) if (Mask & (1u << Channel)) {
        AppWrite(AppChannel, Channel);
        AppWrite(AppCommand, 1);
        if (!AppWaitIdle(100000u)) return 0;
    }
    return 1;
}
int FirApply(const FirConfiguration *Configuration)
{
    if (!FirStopped()) return 0;
    HardwareUncertain = 1;
    AppWrite(AppControl, 0);
    AppWrite(AppCommand, 2);
    if (!AppWaitIdle(100000u)) return 0;
    for (uint32_t Channel = 0; Channel < 8; Channel++) {
        const FirChannel *Selected = &Configuration->Channels[Channel];
        if (Selected->Enabled) {
            if (!AppLoadChannel(Channel, Selected->Segments, Selected->Coefficients)) return 0;
        } else {
            AppWrite(AppChannel, Channel);
            AppWrite(AppChannelConfig, 0);
        }
    }
    AppWrite(AppIrqEnable, 0);
    AppWrite(AppIrqStatus, 3);
    HardwareUncertain = (AppRead(AppStatus) & 12u) != 0;
    return !HardwareUncertain;
}
void FirBegin(void)
{
    CopyConfiguration(&StagedConfiguration, &ActiveConfiguration);
    ConfigurationPending = 1;
}
int FirSetSegments(uint32_t Channel, uint32_t Segments)
{
    if (!ConfigurationPending || Channel >= 8 || Segments > 31 || (Channel >= 4 && (Segments & 24u))) return 0;
    FirChannel *Selected = &StagedConfiguration.Channels[Channel];
    Selected->Segments = (uint8_t)Segments;
    Selected->Enabled = Segments != 0;
    for (uint32_t Index = 0; Index < 82; Index++) Selected->Coefficients[Index] = 0;
    for (uint32_t Index = 0; Index < 3; Index++) Selected->Written[Index] = 0;
    return 1;
}
int FirSetCoefficients(uint32_t Channel, uint32_t Offset, const int32_t *Values, uint32_t Count)
{
    if (!ConfigurationPending || Channel >= 8 || Count == 0 || Offset >= 82) return 0;
    FirChannel *Selected = &StagedConfiguration.Channels[Channel];
    if (Offset + Count > FirLength(Selected->Segments)) return 0;
    for (uint32_t Index = 0; Index < Count; Index++) if (Values[Index] < -32768 || Values[Index] > 32767) return 0;
    for (uint32_t Index = 0; Index < Count; Index++) {
        Selected->Coefficients[Offset + Index] = (int16_t)Values[Index];
        Selected->Written[(Offset + Index) >> 5] |= 1u << ((Offset + Index) & 31u);
    }
    return 1;
}
int FirPreset(uint32_t Channel, int Impulse)
{
    if (!ConfigurationPending || Channel >= 8) return 0;
    FirChannel *Selected = &StagedConfiguration.Channels[Channel];
    uint32_t Length = FirLength(Selected->Segments);
    if (!Length) return 0;
    for (uint32_t Index = 0; Index < Length; Index++) {
        Selected->Coefficients[Index] = Impulse ? (Index == 0 ? 32767 : 0) : (int16_t)(Length == 1 ? 32767u : DivideUnsigned(32768u, Length));
        Selected->Written[Index >> 5] |= 1u << (Index & 31u);
    }
    return 1;
}
int FirCommit(void)
{
    if (!ConfigurationPending || !FirStopped()) return 0;
    uint32_t Enabled = 0;
    for (uint32_t Channel = 0; Channel < 8; Channel++) {
        FirChannel *Selected = &StagedConfiguration.Channels[Channel];
        Enabled += Selected->Enabled;
        for (uint32_t Index = 0; Index < FirLength(Selected->Segments); Index++)
            if (Selected->Enabled && !(Selected->Written[Index >> 5] & (1u << (Index & 31u)))) return 0;
    }
    if (!Enabled || !FirApply(&StagedConfiguration)) return 0;
    CopyConfiguration(&ActiveConfiguration, &StagedConfiguration);
    ConfigurationPending = 0;
    ConfigurationVersion++;
    return 1;
}
int FirDefaults(void)
{
    if (!FirStop()) return 0;
    FirBegin();
    for (uint32_t Channel = 0; Channel < 8; Channel++) {
        if (!FirSetSegments(Channel, Channel < 4 ? 31 : 7) || !FirPreset(Channel, 0)) return 0;
    }
    if (!FirCommit() || !FirClear(255)) return 0;
    return AppSetNetwork(0xc0a800ffu, 65535u, 0xffffffffu, 8080u);
}
int FirStart(int TestMode)
{
    uint32_t Mode = TestMode ? 3u : 1u;
    if (ConfigurationPending || HardwareUncertain) return 0;
    uint32_t Error = AppRead(AppAdcError);
    /* Run寄存器在ADC停采后仍可能为1；不能把它当作采样正在推进的证明。 */
    if (Error == 0 && (AppRead(AppControl) & 3u) == Mode &&
        (AppRead(AppStatus) & 29u) == 17u) return 1;
    if (!FirStop()) return 0;
    Error = AppRead(AppAdcError);
    if (Error != 0) {
        AdcLastError = Error;
        /* Command=2由现有RTL完成ADC局部复位，不重启CPU、网络或FIR历史。 */
        AppWrite(AppCommand, 2u);
        if (!AppWaitIdle(200000u)) return 0;
    }
    if ((AppRead(AppStatus) & 29u) != 17u) return 0;
    AppWrite(AppControl, Mode);
    if ((AppRead(AppControl) & 3u) != Mode) return 0;
    if (Error != 0) AdcRecoveries++;
    return 1;
}

int FirService(void)
{
    uint32_t Control = AppRead(AppControl);
    if ((Control & 3u) != 1u) return 0;
    uint32_t Error = AppRead(AppAdcError);
    if (Error == 0) return 1;
    AdcLastError = Error;
    /* 只自动重试FRSTDATA错误；超时和数据堵塞仍等待显式处理。 */
    if (Error == 4u && !ConfigurationPending && !HardwareUncertain)
        return FirStart(0);
    return 0;
}
